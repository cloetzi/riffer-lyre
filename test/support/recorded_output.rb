# frozen_string_literal: true

class RecordedOutput
  WAIT_SECONDS = 10

  attr_reader :prompts, :finished

  def initialize(answered: false)
    @text = +""
    @lines = Queue.new
    @prompts = []
    @finished = 0
    @answered = answered
  end

  def during_turn(prompt)
    @prompts << prompt
    yield
  end

  def text(piece) = @text << piece

  def end_text = add_text(:text)

  def end_answer = add_text(:answer)

  def notice(line) = @lines << [:notice, line]

  def last_notice(line) = notice(line)

  def send_again = @lines << [:again]

  def answered? = @answered

  def done = @finished += 1

  def take(count) = Array.new(count) { @lines.pop(timeout: WAIT_SECONDS) }

  def rest = Array.new(@lines.size) { @lines.pop }

  private

  def add_text(kind)
    @lines << [kind, @text.strip]
    @text = +""
  end
end
