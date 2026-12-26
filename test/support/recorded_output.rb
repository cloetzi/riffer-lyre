# frozen_string_literal: true

class RecordedOutput
  WAIT_SECONDS = 10

  def initialize
    @text = +""
    @lines = Queue.new
  end

  def during_turn = yield

  def text(piece) = @text << piece

  def end_text
    @lines << [:text, @text.strip]
    @text = +""
  end

  def notice(line) = @lines << [:notice, line]

  def take(count) = Array.new(count) { @lines.pop(timeout: WAIT_SECONDS) }

  def rest = Array.new(@lines.size) { @lines.pop }
end
