# frozen_string_literal: true

class RecordedOutput
  WAIT_SECONDS = 10

  attr_reader :prompts, :finished

  def initialize
    @text = +""
    @lines = Queue.new
    @prompts = []
    @finished = 0
    @ends = Queue.new
  end

  def during_turn(prompts)
    @prompts += prompts
    yield
  end

  def join(prompt) = @prompts << prompt

  def text(piece) = @text << piece

  def end_text = add_text(:text)

  def end_answer = add_text(:answer)

  def file(bytes, filename, caption) = @lines << [:file, filename, bytes, caption]

  def notice(line)
    yield if block_given?
    @lines << [:notice, line]
  end

  def last_notice(line) = notice(line)

  def done
    @finished += 1
    @ends << true
  end

  def wait_until_finished = @ends.pop(timeout: WAIT_SECONDS)

  def take(count) = Array.new(count) { @lines.pop(timeout: WAIT_SECONDS) }

  def rest = Array.new(@lines.size) { @lines.pop }

  private

  def add_text(kind)
    @lines << [kind, @text.strip]
    @text = +""
  end
end
