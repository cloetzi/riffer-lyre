# frozen_string_literal: true

class Lyre::SideTurn::LastText
  # @dynamic answer
  attr_reader :answer

  def initialize
    @text = +""
  end

  def text(piece)
    @text << piece
  end

  def end_text
    @text = +""
  end

  def end_answer
    @answer = @text.strip
  end

  def file(_bytes, _filename, _caption) = nil

  def notice(_line) = nil
end
