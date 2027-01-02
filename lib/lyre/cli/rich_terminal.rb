# frozen_string_literal: true

class Lyre::CLI::RichTerminal
  THINKING = "thinking…"

  def initialize(frame:, renderer:, theme:)
    @frame = frame
    @renderer = renderer
    @theme = theme
    @text = +""
  end

  def during_turn(_prompts)
    @frame.status(@theme.dim(THINKING))
    yield
  ensure
    @frame.status("")
  end

  def join(_prompt) = nil

  def text(piece)
    @text << piece
  end

  def end_text
    source = Lyre::Printable.of(@text.gsub("\t", Riffer::Rig::Terminal::Markdown::TAB))
    @text = +""
    rendered = Riffer::Rig::Terminal::Markdown.render(source, theme: @theme, width: @frame.width)
    @frame.append("\n#{rendered}") unless rendered.empty?
  end

  def end_answer = end_text

  def file(_bytes, _filename, _caption) = nil

  def notice(line)
    puts(line)
    yield if block_given?
  end

  def last_notice(line) = notice(line)

  def done = nil

  def puts(lines)
    @renderer.notice(Lyre::Printable.of(Array(lines).join("\n")))
  end
end
