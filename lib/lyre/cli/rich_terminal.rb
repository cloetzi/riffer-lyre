# frozen_string_literal: true

# Prototype: uses riffer-rig's internal terminal display components.
# These are NOT public API yet (see https://github.com/cloetzi/riffer-lyre/issues/144).
# Pin riffer-rig and expect breakage on upgrade.
class Lyre::CLI::RichTerminal
  def initialize(frame:, theme:)
    @frame = frame
    @theme = theme
    @buffer = +""
  end

  def during_turn(_prompts)
    @frame.status("thinking…")
    yield
  ensure
    @frame.status("")
  end

  def join(_prompt) = nil

  def text(piece)
    @buffer << piece
  end

  def end_text
    flush_buffer
  end

  def end_answer
    flush_buffer
  end

  def notice(line)
    flush_buffer
    @frame.append(line)
  end

  def last_notice(line)
    notice(line)
  end

  def done
    flush_buffer
    @frame.status("")
  end

  private

  def flush_buffer
    return if @buffer.empty?

    rendered = Riffer::Rig::Terminal::Markdown.render(@buffer, theme: @theme, width: @frame.width)
    @frame.append(rendered)
    @buffer = +""
  end
end
