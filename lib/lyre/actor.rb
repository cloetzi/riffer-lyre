# frozen_string_literal: true

class Lyre::Actor
  Dropped = Data.define(:reason, :lost)

  STOP = /\A[^[:alnum:]]*stop[^[:alnum:]]*\z/i
  RETRY = /\A[^[:alnum:]]*retry[^[:alnum:]]*\z/i
  IDLE_SECONDS = 30 * 60
  CLOSE_SECONDS = 5
  CANCEL_SECONDS = 5

  def initialize(
    conversation,
    output:,
    log:,
    idle_seconds: IDLE_SECONDS,
    close_seconds: CLOSE_SECONDS,
    cancel_seconds: CANCEL_SECONDS
  )
    @conversation = conversation
    @output = output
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
    @worker = Thread.new { work }
  end

  def post(text)
    message = text.scrub
    @mutex.synchronize do
      raise ClosedQueueError, "the conversation is closed" if @closing

      if message.match?(STOP)
        drop_all if stoppable?
      else
        @waiting << message
      end

      @arrived.signal
    end
  end

  def stop
    @mutex.synchronize do
      stopping = stoppable?
      drop_all if stopping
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
      @waiting = [dropped("Closing.")].reject { |entry| entry.lost.zero? }
      @arrived.signal
    end

    return if @worker.join(@close_seconds)

    @mutex.synchronize { cancel_turn }
    @worker.kill.join(@cancel_seconds) unless @worker.join(@cancel_seconds)
  end

  private

  def stoppable? = @waiting.any?(String) || (@running && !@stopped)

  def drop_all
    @waiting = [dropped("Stopped.")]
    cancel_turn
  end

  def dropped(reason)
    Dropped.new(reason:, lost: @waiting.sum { |entry| entry.is_a?(Dropped) ? entry.lost : 1 })
  end

  def cancel_turn
    @stopped = true
    @conversation.cancel
  end

  def work
    while (entry = take)
      entry.is_a?(Dropped) ? tell_dropped(entry) : answer(entry)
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
      @running = entry.is_a?(String)
      entry
    end
  end

  def wait_for_entry
    until @waiting.any? || @closing
      woken = @arrived.wait(@mutex, @conversation.open? ? @idle_seconds : nil)
      @conversation.close unless woken
    end
  end

  def answer(text)
    failed = @failed
    message = failed && text.match?(RETRY) ? failed : text
    @failed = nil
    # @type var stop_reason: Symbol?
    stop_reason = nil
    error = failure_of { stop_reason = @conversation.turn(message, @output, stopped: -> { @stopped }) }
    if error
      recover(error, message)
    elsif !%i[completed cancelled].include?(stop_reason)
      tell("The answer is not complete: #{stop_reason}")
    end
  end

  def recover(error, message)
    @conversation.close
    return if @stopped

    @failed = message
    reason = Lyre::OneLine.of(Riffer::Rig::Runtime::ErrorMessage.of(error))
    tell("The answer failed: #{reason} (send \"retry\" to try again)")
  end

  def tell_dropped(dropped)
    lost = dropped.lost
    count = lost == 1 ? "1 waiting message was dropped." : "#{lost} waiting messages were dropped."
    tell(lost.zero? ? dropped.reason : "#{dropped.reason} #{count}")
  end

  def tell(line)
    failure_of { @output.notice(line) }
  end

  def failure_of
    yield
    nil
  rescue StandardError => e
    @log.call("conversation #{@conversation.id}: #{e.class}")
    e
  end
end
