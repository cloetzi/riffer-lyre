# frozen_string_literal: true

require "test_helper"
require "stringio"

describe Lyre::CLI::Terminal do
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }
  let(:terminal) { Lyre::CLI::Terminal.new(out:, err:) }

  def write(*pieces)
    pieces.each { |piece| terminal.text(piece) }
    terminal.end_text
    out.string
  end

  it "ends the line of a text" do
    assert_equal("It is noon.\n", write("It is ", "noon."))
  end

  it "adds no line after a text that ends its own" do
    assert_equal("It is noon.\n", write("It is noon.\n", ""))
  end

  it "adds no line when nothing was written since the last text" do
    write("It is noon.")
    terminal.end_text

    assert_equal("It is noon.\n", out.string)
  end

  it "prints an answer and notices" do
    terminal.text("It is noon.")
    terminal.end_answer
    terminal.notice("no disk")
    terminal.last_notice("Stopped.")

    assert_equal(["It is noon.\n", "no disk\nStopped.\n"], [out.string, err.string])
  end

  it "tells that a notice has arrived once it is printed" do
    seen = nil
    terminal.notice("no disk") { seen = err.string.dup }

    assert_equal("no disk\n", seen)
  end
end
