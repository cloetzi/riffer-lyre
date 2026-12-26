# frozen_string_literal: true

class Lyre::CLI::Terminal
  def initialize(out:, err:)
    @out = out
    @err = err
    @line_open = false
  end

  def during_turn = yield

  def text(piece)
    @out.write(piece)
    @out.flush
    @line_open = !piece.end_with?("\n") unless piece.empty?
  end

  def end_text
    @out.puts if @line_open
    @line_open = false
  end

  def notice(line)
    @err.puts(line)
  end
end
