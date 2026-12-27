# frozen_string_literal: true

require "test_helper"
require "stringio"

describe Lyre::CLI::RichTerminal do
  let(:io) { StringIO.new }
  let(:theme) { Riffer::Rig::Terminal::Theme.new(enabled: false) }
  let(:frame) { Riffer::Rig::Terminal::Frame.new(io:, theme:) }
  let(:terminal) { Lyre::CLI::RichTerminal.new(frame:, theme:) }

  it "buffers text until end_text" do
    terminal.text("Hello")
    terminal.text(" world")

    assert_empty(io.string)
  end

  it "flushes the buffer on end_text" do
    terminal.text("Hello world")
    terminal.end_text

    assert_includes(io.string, "Hello world")
  end

  it "renders markdown on flush" do
    terminal.text("**bold** and `code`")
    terminal.end_text

    assert_includes(io.string, "bold")
  end

  it "flushes the buffer on end_answer" do
    terminal.text("The answer.")
    terminal.end_answer

    assert_includes(io.string, "The answer.")
  end

  it "flushes the buffer before a notice" do
    terminal.text("Buffer")
    terminal.notice("A notice")

    assert_includes(io.string, "Buffer")
  end

  it "appends the notice after the buffer" do
    terminal.text("Buffer")
    terminal.notice("A notice")

    assert_includes(io.string, "A notice")
  end

  it "appends a last_notice" do
    terminal.last_notice("Stopped.")

    assert_includes(io.string, "Stopped.")
  end

  it "flushes the buffer on done" do
    terminal.text("Done")
    terminal.done

    assert_includes(io.string, "Done")
  end

  it "does nothing on join" do
    assert_nil(terminal.join(nil))
  end

  it "does nothing when flushing an empty buffer" do
    terminal.end_text

    assert_empty(io.string)
  end
end
