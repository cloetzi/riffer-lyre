# frozen_string_literal: true

class Lyre::Conversation::NotedOutput
  def initialize(output, &note)
    @output = output
    @note = note
  end

  def text(piece) = @output.text(piece)

  def end_text = @output.end_text

  def end_answer = @output.end_answer

  def file(bytes, filename, caption) = @output.file(bytes, filename, caption)

  def notice(line, &)
    @output.notice(line, &)
    @note.call(line)
  end
end
