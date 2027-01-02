# frozen_string_literal: true

class Lyre::CLI::Terminal
  def initialize(out:, err:)
    @out = out
    @err = err
    @line_open = false
  end

  def during_turn(_prompts) = yield

  def join(_prompt) = nil

  def text(piece)
    @out.write(piece)
    @out.flush
    @line_open = !piece.end_with?("\n") unless piece.empty?
  end

  def end_text
    @out.puts if @line_open
    @line_open = false
  end

  def file(_bytes, _filename, _caption) = nil

  def notice(line)
    @err.puts(line)
    yield if block_given?
  end

  def end_answer = end_text

  def last_notice(line) = notice(line)

  def done = nil
end
