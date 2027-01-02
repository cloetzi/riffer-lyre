# frozen_string_literal: true

class Lyre::OpenQuestion
  Answers = Data.define(:yes, :no, :dropped)

  YES = /\A[^[:alnum:]]*yes[^[:alnum:]]*\z/i

  WAITED_FOR = Answers.new(yes: -> { }, no: -> { }, dropped: -> { })
  CHECK_SECONDS = 0.05

  def initialize
    @mutex = Mutex.new
    @replied = ConditionVariable.new
  end

  def current = @mutex.synchronize { @open }

  def open? = !current.nil?

  def delivered
    @mutex.synchronize { @open if @open.equal?(@delivered) }
  end

  def ask(text, answers, output)
    drop
    @mutex.synchronize { @open = answers }
    written = false
    begin
      output.notice(text) { @mutex.synchronize { @delivered = answers } }
      written = true
    ensure
      close(answers) unless written
    end
  end

  def wait(text, output, seconds:)
    deadline = now + seconds
    answers = WAITED_FOR.dup
    @mutex.synchronize do
      @reply = nil
      @awaited = answers
    end

    begin
      ask(text, answers, output)
      loop do
        outcome = outcome_or_wait(yield || (now >= deadline ? :timed_out : nil))
        return outcome if outcome
      end

    ensure
      close(answers)
    end
  end

  def allow(answers, words) = words.match?(YES) && reply(answers, :allowed)

  def refuse(answers) = reply(answers, :refused)

  def reopen(answers)
    @mutex.synchronize { @open = @delivered = answers }
  end

  def answer(answers, words, again:)
    return if answers.nil? || !answers.equal?(delivered)

    if words.match?(YES) || (again && answers.equal?(@confirmed))
      @confirmed = answers
      line = answers.yes.call
      close(answers)
      line
    else
      close(answers)
      answers.no.call
      nil
    end
  end

  def decline = take&.no&.call

  def drop = take&.dropped&.call

  private

  def reply(answers, reply)
    @mutex.synchronize do
      next false unless @awaited && [answers, @open].all? { |other| @awaited.equal?(other) }

      @open = nil
      @reply = reply
      @replied.signal
      true
    end
  end

  def outcome_or_wait(ended)
    @mutex.synchronize do
      outcome = ended == :stopped ? ended : @reply || ended
      if outcome
        @open = nil
      else
        @replied.wait(@mutex, CHECK_SECONDS)
      end

      outcome
    end
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def take
    @mutex.synchronize do
      open = @open
      @open = nil
      open
    end
  end

  def close(answers)
    @mutex.synchronize { @open = nil if @open.equal?(answers) }
  end
end
