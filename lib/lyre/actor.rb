# frozen_string_literal: true

class Lyre::Actor
  Message = Data.define(:prompt, :output, :question)
  Notice = Data.define(:line, :output)
  Saying = Data.define(:text, :job, :output)
  Interrupted = Data.define(:prompts, :outputs)
  Stopped = Data.define(:lost, :output)

  STOP = /\A[^[:alnum:]]*stop[^[:alnum:]]*\z/i
  RETRY = /\A[^[:alnum:]]*retry[^[:alnum:]]*\z/i
  IDLE_SECONDS = 30 * 60
  CLOSE_SECONDS = 5
  CANCEL_SECONDS = 5
  SPOKEN_YES = /\A[^[:alnum:]]*yes\b/i
  ONLY_WRITTEN = "I only count a written \"yes\", so I took that as a no. Ask me again if you want it."
  INTERRUPTED = "I was interrupted before this answer was finished, and tools may have done part of the work. " \
    "Send \"retry\" to run it again."

  def initialize(
    conversation,
    attachments:,
    background:,
    log:,
    broken:,
    idle_seconds: IDLE_SECONDS,
    close_seconds: CLOSE_SECONDS,
    cancel_seconds: CANCEL_SECONDS
  )
    @conversation = conversation
    @attachments = attachments
    @background = background
    @log = log
    @idle_seconds = idle_seconds
    @close_seconds = close_seconds
    @cancel_seconds = cancel_seconds
    @mutex = Mutex.new
    @arrived = ConditionVariable.new
    @waiting = []
    @said_meanwhile = []
    @running = false
    @stopped = false
    @closing = false
    @leaving = false
    @cut = false
    failed = -> (error) { broken.call("conversation #{conversation.id}: ended by #{error}") }
    @worker = Lyre::Worker.start(failed:) { work }
  end

  def post(prompt, output)
    prompt = prompt.with(text: prompt.text.scrub, said: prompt.said&.scrub)
    return receive(prompt, output) unless owner_says?(prompt, STOP)

    return if stop(output)

    failure_of { @conversation.question.decline }
    output.done
  end

  def tell(line, output) = add(Notice.new(line:, output:))

  def say(text, output, job:) = add(Saying.new(text:, job:, output:))

  def resume(prompts, outputs) = add(Interrupted.new(prompts:, outputs:))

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
      @closing = @leaving = true
      @waiting = @waiting.grep_v(Message)
      @arrived.signal
    end

    return if @worker.join(@close_seconds)

    @mutex.synchronize { cut_turn }
    @worker.kill.join(@cancel_seconds) unless @worker.join(@cancel_seconds)
  end

  private

  def receive(prompt, output)
    question = @conversation.question
    delivered = question.delivered
    words = prompt.said || prompt.text
    from_owner = prompt.source == "owner"
    return output.done if from_owner && prompt.attachments.empty? && question.allow(delivered, words)

    add(Message.new(prompt:, output:, question: delivered))
    question.allow(delivered, words) || question.refuse(delivered) if from_owner
  end

  def add(entry)
    @mutex.synchronize do
      raise ClosedQueueError, "the conversation is closed" if @closing

      @background.busy(@conversation.id)
      @waiting << entry
      @arrived.signal
    end
  end

  def stoppable? = @waiting.any?(Message) || (@running && !@stopped)

  def drop_all(output)
    messages = messages_in(@waiting)
    stops = @waiting.flat_map { |entry| entry.is_a?(Stopped) ? [entry] : [] }
    (messages + stops).each { |entry| entry.output.done }
    lost = stops.sum(messages.size, &:lost)
    @waiting = [*@waiting.grep_v(Message).grep_v(Stopped), Stopped.new(lost:, output:)]
    cancel_turn
  end

  def cancel_turn
    @stopped = true
    @conversation.cancel
    @background.recheck
  end

  def cut_turn
    @cut = true
    cancel_turn
  end

  def unanswerable(from_owner)
    @mutex.synchronize do
      cut_turn if from_owner && @leaving
      next :stopped if @stopped

      :unattended if @closing || !from_owner
    end
  end

  def wrote_meanwhile?(joinable) = @mutex.synchronize { joining_messages(joinable).any? }

  def joining_messages(joinable)
    messages_in(@waiting.take_while { |entry| joinable && entry.is_a?(Message) && joins?(entry) })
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
        failure_of { @conversation.question.decline }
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
    @background.idle(@conversation.id) if @waiting.empty?
    until @waiting.any? || @closing
      woken = @arrived.wait(@mutex, @conversation.open? ? @idle_seconds : nil)
      @conversation.close unless woken
    end
  end

  def answer(message)
    output = message.output
    outputs = [output]
    failed = @failed if owner_says?(message.prompt, RETRY)
    @failed = nil if failed
    prompts = failed || [message.prompt]
    joinable = prompts.all? { |prompt| prompt.source == "owner" }
    joining = lambda do
      joined = take_joining(joinable, output)
      prompts += joined.map(&:prompt)
      outputs += joined.map(&:output)
      joined.each { |entry| output.join(entry.prompt) }
      joined.map(&:prompt)
    end

    unanswerable = -> { unanswerable(joinable) || say_meanwhile }
    wrote = -> { wrote_meanwhile?(joinable) }
    # @type var stop_reason: Symbol?
    stop_reason = nil
    # @type var settled: String?
    settled = nil
    error = failure_of {
      stopped = -> { @stopped }
      output.during_turn(prompts) do
        settled = answer_question(message, again: !failed.nil?)
        if settled
          write_last(settled, output)
        else
          prompts = prompts.map { |prompt| fetch_attachments(prompt, message.question, output) }
          @background.settle(@conversation.id, stopped:)
          again = !failed.nil?
          stop_reason = @conversation.turn(prompts, output, again:, stopped:, joining:, unanswerable:, wrote:)
        end

        stop_reason
      end
    }
    if error
      recover(error, prompts, output)
    elsif settled.nil? && !%i[completed cancelled].include?(stop_reason)
      write_last("The answer is not complete: #{stop_reason}", output)
    end

    save_said_meanwhile
    make_offer(output) if stop_reason == :completed && joinable
    failure_of { @attachments.release }
    outputs.each { |finished| finish_output(finished) } unless @cut
  end

  def answer_question(message, again:)
    prompt = message.prompt
    question = @conversation.question
    return question.answer(message.question, prompt.said || prompt.text, again:) if prompt.source == "owner"

    question.drop
    nil
  end

  def make_offer(output)
    quiet = @mutex.synchronize { @waiting.empty? && !@closing }
    failure_of { @conversation.make_offer(output) } if quiet
  end

  def messages_in(entries) = entries.flat_map { |entry| entry.is_a?(Message) ? [entry] : [] }

  def take_joining(joinable, output)
    return [] if @conversation.question.open?

    waiting = @mutex.synchronize { joining_messages(joinable) }
    fetched = fetch_until_failure(waiting)
    taken = @mutex.synchronize do
      still_there = @waiting.first(fetched.size) == waiting.first(fetched.size)
      @waiting = @waiting.drop(fetched.size) if still_there
      still_there
    end

    return [] unless taken

    waiting.zip(fetched).filter_map do |message, attached|
      next unless attached

      tell_fetched(attached, message.question, output)
      message.with(prompt: attached.prompt)
    end
  end

  def fetch_until_failure(messages)
    # @type var fetched: Array[Lyre::Attachments::Fetched]
    fetched = []
    failed = messages.find do |message|
      failure_of { fetched << @attachments.fetch(message.prompt, stopped: -> { @stopped }) }
    end

    @later = failed if failed
    fetched
  end

  def fetch_attachments(prompt, question, output)
    fetched = @attachments.fetch(prompt, stopped: -> { @stopped })
    tell_fetched(fetched, question, output)
    fetched.prompt
  end

  def tell_fetched(fetched, question, output)
    tell_lines(fetched.lines, output)
    tell_lines([ONLY_WRITTEN], output) if question && spoken_yes?(fetched.prompt)
  end

  def spoken_yes?(prompt)
    prompt.attachments.any? { |attachment| attachment.kind == "heard" } && prompt.said.to_s.match?(SPOKEN_YES)
  end

  def tell_lines(lines, output)
    lines.each do |line|
      failure_of { output.notice(line) }
      failure_of { @conversation.note(line) }
    end
  end

  def joins?(message)
    prompt = message.prompt
    prompt.source == "owner" && !owner_says?(prompt, RETRY) && !message.equal?(@later)
  end

  def owner_says?(prompt, words)
    prompt.source == "owner" && (prompt.said || prompt.text).match?(words)
  end

  def recover(error, prompts, output)
    @conversation.close
    return if @stopped

    @failed = prompts
    write_last("The answer failed: #{Lyre::ModelFailure.message(error)} (send \"retry\" to try again)", output)
  end

  def say_now(entry)
    failure_of { @conversation.question.drop }
    deliver(entry)
    save_said(entry)
  end

  def say_meanwhile
    sayings = @mutex.synchronize do
      found = @waiting.flat_map { |entry| entry.is_a?(Saying) ? [entry] : [] }
      @waiting -= found
      found
    end

    sayings.each { |entry| deliver(entry) }
    @said_meanwhile += sayings
    nil
  end

  def save_said_meanwhile
    @said_meanwhile.each { |entry| save_said(entry) }
    @said_meanwhile = []
  end

  def deliver(entry)
    output = entry.output
    failure_of { output.last_notice(entry.text) }
    finish_output(output)
  end

  def save_said(entry)
    failure_of { @conversation.say(entry.text, job: entry.job) }
  end

  def recover_interrupted(entry)
    @failed = entry.prompts
    entry.outputs.first(1).each { |output| write_last(INTERRUPTED, output) }
    entry.outputs.each { |output| finish_output(output) }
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
