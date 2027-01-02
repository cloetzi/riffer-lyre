# frozen_string_literal: true

require "test_helper"
require "stringio"

describe Lyre::CLI::RichTerminal do
  let(:screen) { StringIO.new }
  let(:theme) { Riffer::Rig::Terminal::Theme.new(enabled: true) }
  let(:frame) { Riffer::Rig::Terminal::Frame.new(io: screen, theme:) }
  let(:renderer) { Riffer::Rig::Terminal::Renderer.new(io: screen, theme:) }
  let(:terminal) { Lyre::CLI::RichTerminal.new(frame:, renderer:, theme:) }

  def write(*pieces)
    pieces.each { |piece| terminal.text(piece) }
    terminal.end_text
    screen.string
  end

  describe "#during_turn" do
    let(:statuses) { [] }

    before do
      seen = statuses
      frame.define_singleton_method(:status) { |status| seen << status }
    end

    it "says that the model is thinking until the turn ends" do
      result = terminal.during_turn([]) do
        statuses << :turn
        :completed
      end

      assert_equal([:completed, [theme.dim(Lyre::CLI::RichTerminal::THINKING), :turn, ""]], [result, statuses])
    end

    it "takes the status away when the turn fails" do
      begin
        terminal.during_turn([]) { raise IOError }
      rescue IOError
        statuses << :failed
      end

      assert_equal(["", :failed], statuses.last(2))
    end
  end

  describe "#end_text" do
    it "shows nothing for a text that is only blank" do
      assert_empty(write(" ", "\n"))
    end

    it "shows the pieces as one Markdown text" do
      assert_equal("\n#{theme.bold("It is noon.")}\n", write("**It is ", "noon.**"))
    end

    it "shows each text once" do
      write("One.")

      assert_equal("\nOne.\n\nTwo.\n", write("Two."))
    end

    it "keeps the indent of code that has tabs" do
      assert_includes(write("```\n\tputs 1\n```"), theme.code("    puts 1"))
    end

    it "removes control characters that a terminal would act on" do
      assert_equal("\na[2Jb\n", write("a\e[2J\u202Eb"))
    end
  end

  it "shows an answer" do
    terminal.text("It is noon.")
    terminal.end_answer

    assert_equal("\nIt is noon.\n", screen.string)
  end

  it "tells that a notice has arrived once it is shown" do
    seen = nil
    terminal.notice("no disk") { seen = screen.string.dup }

    assert_includes(seen, "no disk")
  end

  it "shows a last notice without control characters" do
    terminal.last_notice("Stop\e[2Jped.")

    assert_includes(screen.string, "Stop[2Jped.")
  end

  it "shows each line of a list" do
    terminal.puts(["no disk", "no model"])

    assert_equal(%w[disk model], screen.string.scan(/no (\w+)/).flatten)
  end
end
