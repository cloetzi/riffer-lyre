# frozen_string_literal: true

class Lyre::CLI::Keyboard
  def initialize(keys:, frame:, renderer:, interrupt:)
    @keys = keys
    @frame = frame
    @renderer = renderer
    @interrupt = interrupt
    @editor = Riffer::Rig::Terminal::LineEditor.new
    @lines = Queue.new
    @reader = Thread.new { read }
  end

  def each
    while (line = @lines.pop)
      @renderer.echo(line)
      yield line
    end
  end

  def close
    @reader.kill.join
  end

  private

  def read
    while (key = @keys.pop)
      key.name == :ctrl_c ? @interrupt.call : press(key)
    end

  ensure
    @lines.close
  end

  def press(key)
    return if @lines.closed?

    line = @editor.text
    case key.name
    when :enter
      @lines << line unless line.strip.empty?
      @editor = @editor.submit
    when :ctrl_d
      @lines.close if line.empty?
    else
      @editor = @editor.press(key)
    end

    @frame.input(@editor)
  end
end
