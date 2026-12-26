# frozen_string_literal: true

class Lyre::Actor
  Message = Data.define(:prompt, :output)
  Notice = Data.define(:line, :output)
  Saying = Data.define(:text, :job, :output)
  Interrupted = Data.define(:prompt, :output)
  Stopped = Data.define(:lost, :output)

  STOP = /\A[^[:alnum:]]*stop[^[:alnum:]]*\z/i
  RETRY = /\A[^[:alnum:]]*retry[^[:alnum:]]*\z/i
  IDLE_SECONDS = 30 * 60
  CLOSE_SECONDS = 5
  CANCEL_SECONDS = 5
  INTERRUPTED = "I was interrupted before this answer was finished, and tools may have done part of the work. " \
    "Send \"retry\" to run it again."

  def initialize(
    conversation,
    log:,
    broken:,
    idle_seconds: IDLE_SECONDS,
    close_seconds: CLOSE_SECONDS,
    cancel_seconds: CANCEL_SECONDS
  )
    @conversation = conversation
    @log = log
    @idle_seconds = idle_seconds
    @close_seconds = close_seconds
    @cancel_seconds = cancel_seconds
    @mutex = Mutex.new
    @arrived = ConditionVariable.new
    @waiting = []
    @running = false
    @stopped = false
    @closing = false
    @cut = false
    failed = -> (error) { broken.call("conversation #{conversation.id}: ended by #{error}") }
    @worker = Lyre::Worker.start(failed:) { work }
  end

  def post(prompt, output)
    prompt = prompt.with(text: prompt.text.scrub, said: prompt.said&.scrub)
    return add(Message.new(prompt:, output:)) unless owner_says?(prompt, STOP)

    output.done unless stop(output)
  end

  def tell(line, output) = add(Notice.new(line:, output:))

  def say(text, output, job:) = add(Saying.new(text:, job:, output:))

  def resume(prompt, output) = add(Interrupted.new(prompt:, output:))

  def stop(output)
    @mutex.synchronize do
      stopping = stoppable?
      drop_all(output) if stopping
      @arrived.signal
      stopping
    end
  end

  def finish
    @mutex.synchronize do
      @closing = true
      @arrived.signal
    end

    @worker.join
  end

  def close
    @mutex.synchronize do
      @closing = true
      @waiting = @waiting.grep_v(Message)
      @arrived.signal
    end

    return if @worker.join(@close_seconds)

    @mutex.synchronize do
      @cut = true
      cancel_turn
    end

    @worker.kill.join(@cancel_seconds) unless @worker.join(@cancel_seconds)
  end

  private

  def add(entry)
    @mutex.synchronize do
      raise ClosedQueueError, "the conversation is closed" if @closing

      @waiting << entry
      @arrived.signal
    end
  end

  def stoppable? = @waiting.any?(Message) || (@running && !@stopped)

  def drop_all(output)
    messages = @waiting.grep(Message)
    stops = @waiting.flat_map { |entry| entry.is_a?(Stopped) ? [entry] : [] }
    (messages + stops).each { |entry| entry.output.done }
    lost = stops.sum(messages.size, &:lost)
    @waiting = [*@waiting.grep_v(Message).grep_v(Stopped), Stopped.new(lost:, output:)]
    cancel_turn
  end

  def cancel_turn
    @stopped = true
    @conversation.cancel
  end

  def work
    while (entry = take)
      case entry
      when Message
        answer(entry)
      when Interrupted
        recover_interrupted(entry)
      when Saying
        say_now(entry)
      when Stopped
        finish_with(stopped_line(entry.lost), entry.output)
      else
        finish_with(entry.line, entry.output)
      end
    end

  ensure
    @conversation.close
  end

  def take
    @mutex.synchronize do
      @running = false
      @stopped = false
      wait_for_entry
      entry = @waiting.shift
      @running = entry.is_a?(Message)
      entry
    end
  end

  def wait_for_entry
    until @waiting.any? || @closing
      woken = @arrived.wait(@mutex, @conversation.open? ? @idle_seconds : nil)
      @conversation.close unless woken
    end
  end

  def answer(message)
    output = message.output
    prompt = message.prompt
    failed = @failed
    again = !failed.nil? && owner_says?(prompt, RETRY)
    if failed && again
      prompt = failed
      @failed = nil
    end

    # @type var stop_reason: Symbol?
    stop_reason = nil
    error = failure_of {
      output.during_turn(prompt) do
        stop_reason = @conversation.turn(prompt, output, again:, stopped: -> { @stopped })
      end
    }
    if error
      recover(error, prompt, output)
    elsif !%i[completed cancelled].include?(stop_reason)
      write_last("The answer is not complete: #{stop_reason}", output)
    end

    finish_output(output) unless @cut
  end

  def owner_says?(prompt, words)
    prompt.source == "owner" && (prompt.said || prompt.text).match?(words)
  end

  def recover(error, prompt, output)
    @conversation.close
    return if @stopped

    @failed = prompt
    write_last("The answer failed: #{Lyre::ModelFailure.message(error)} (send \"retry\" to try again)", output)
  end

  def say_now(entry)
    text = entry.text
    output = entry.output
    failure_of { output.last_notice(text) }
    failure_of { @conversation.say(text, job: entry.job) }
    finish_output(output)
  end

  def recover_interrupted(entry)
    @failed = entry.prompt
    finish_with(INTERRUPTED, entry.output)
  end

  def stopped_line(lost)
    return "Stopped." if lost.zero?

    count = lost == 1 ? "1 waiting message was dropped." : "#{lost} waiting messages were dropped."
    "Stopped. #{count}"
  end

  def finish_with(line, output)
    write_last(line, output)
    finish_output(output)
  end

  def write_last(line, output)
    failure_of { output.last_notice(line) }
    failure_of { @conversation.note(line) }
  end

  def finish_output(output)
    failure_of { output.done }
  end

  def failure_of
    yield
    nil
  rescue StandardError => e
    @log.call("conversation #{@conversation.id}: #{e.class}")
    e
  end
end
