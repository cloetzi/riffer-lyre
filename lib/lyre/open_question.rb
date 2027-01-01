# frozen_string_literal: true

class Lyre::OpenQuestion
  Answers = Data.define(:yes, :no, :dropped)

  YES = /\A[^[:alnum:]]*yes[^[:alnum:]]*\z/i

  def initialize
    @mutex = Mutex.new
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
