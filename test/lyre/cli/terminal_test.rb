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

  it "prints a notice to the error output" do
    terminal.notice("no disk")

    assert_equal(["", "no disk\n"], [out.string, err.string])
  end
end
