# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/recorded_output"

describe Lyre::CLI::Keyboard do
  let(:screen) { StringIO.new }
  let(:theme) { Riffer::Rig::Terminal::Theme.new(enabled: false) }
  let(:frame) { Riffer::Rig::Terminal::Frame.new(io: screen, theme:) }
  let(:renderer) { Riffer::Rig::Terminal::Renderer.new(io: screen, theme:) }
  let(:keys) { Queue.new }
  let(:interrupts) { Queue.new }
  let(:keyboard) do
    Lyre::CLI::Keyboard.new(keys:, frame:, renderer:, interrupt: -> { interrupts << true })
  end

  after { keyboard.close }

  def press(*names) = names.each { |name| keys << Riffer::Rig::Terminal::Key.new(name) }

  def type(text) = keys << Riffer::Rig::Terminal::Key.new(:text, text)

  def lines = keyboard.enum_for.to_a

  it "gives each line that is not blank and shows it above the input" do
    type("First")
    press(:enter, :enter)
    type(" ")
    press(:enter)
    type("Second")
    press(:enter, :ctrl_d)

    assert_equal([%w[First Second], "\n› First\n\n› Second\n"], [lines, screen.string])
  end

  it "brings back an earlier line" do
    type("First")
    press(:enter, :up, :enter, :ctrl_d)

    assert_equal(%w[First First], lines)
  end

  it "goes on after Ctrl-D in a line that has text" do
    type("First")
    press(:ctrl_d, :enter, :ctrl_d)

    assert_equal(["First"], lines)
  end

  it "ends when the terminal is gone" do
    keys.close

    assert_empty(lines)
  end

  it "still interrupts on Ctrl-C after Ctrl-D, and takes no more lines" do
    press(:ctrl_d)
    type("Late")
    press(:enter, :ctrl_c)

    assert_equal([[], true], [lines, interrupts.pop(timeout: RecordedOutput::WAIT_SECONDS)])
  end
end
