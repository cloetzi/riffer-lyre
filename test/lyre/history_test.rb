# frozen_string_literal: true

require "test_helper"

describe Lyre::History do
  def entry(source, content, **rest)
    role = {"owner" => "user", "lyre" => "system", "model" => "assistant", "tool" => "tool"}.fetch(source)
    message = {role:, content:, source:, **rest}
    Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at: "2026-01-02T03:04:05.000Z")
  end

  def owner(content) = entry("owner", content)

  def model(content, **) = entry("model", content, **)

  def tool = entry("tool", "noon", tool_call_id: "1", name: "clock")

  describe ".last_said" do
    def last_said(entries, count = 6)
      Lyre::History.last_said(entries, count).map { |entry| entry.message.fetch(:content) }
    end

    it "is empty when nothing is to be carried" do
      assert_empty(last_said([owner("First")], 0))
    end

    it "leaves out what neither the owner nor the model wrote" do
      assert_equal(
        %w[First One.],
        last_said([entry("lyre", "Be terse."), owner("First"), tool, model("One.")])
      )
    end

    it "leaves out a message without text" do
      assert_equal(%w[First], last_said([owner("First"), model(" ")]))
    end

    it "keeps the text, source and time of a message and marks it as carried" do
      call = {id: "1", call_id: "1", name: "clock", arguments: "{}"}
      carried = Lyre::History.last_said([owner("First"), model(" Let me see.\n", tool_calls: [call])], 2).last

      assert_equal(
        [{role: "assistant", content: " Let me see.\n", source: "model", carried: true}, "2026-01-02T03:04:05.000Z"],
        [carried.message, carried.recorded_at]
      )
    end

    it "does not start with an answer whose question was cut off" do
      assert_equal(%w[Second Two.], last_said([owner("First"), model("One."), owner("Second"), model("Two.")], 3))
    end
  end

  describe ".split_last_turn" do
    it "splits before the owner's last message" do
      earlier = [owner("First"), model("One.")]
      last_turn = [owner("Second"), tool, model("Two.")]

      assert_equal([earlier, last_turn], Lyre::History.split_last_turn(earlier + last_turn))
    end
  end

  describe ".tools_ran?" do
    it "tells whether a tool answered" do
      assert_equal(
        [false, true],
        [[owner("First")], [owner("First"), tool]].map { |turn|
          Lyre::History.tools_ran?(turn)
        }
      )
    end
  end
end
