# frozen_string_literal: true

require "test_helper"
require "support/reminders"

describe Lyre::Reminders::Format do
  describe ".dump" do
    it "writes an entry of a YAML list, with each text on one line" do
      reminder = Reminders.build(at: Time.new(2027, 1, 8, 9, 0, 0, "+01:00"), text: "Call:\n\n- \"Bob\"")

      assert_equal(
        "- at: \"2027-01-08 09:00 +01:00\"\n  text: \"Call:\\n\\n- \\\"Bob\\\"\"",
        Lyre::Reminders::Format.dump(reminder)
      )
    end
  end

  describe ".load" do
    [
      "- at: [",
      "at: \"2027-01-08 09:00\"",
      "- just a text",
      "- at: 2027-01-08\n  text: Call",
      "- text: 5\n  cron: \"0 9 * * *\"",
      "- text: Call",
      "- at: \"2027-01-08 09:00\"",
      "- at: \"2027-01-08 09:00\"\n  text: Call\n  tools: all",
      "- at: \"2027-01-08 09:00\"\n  prompt: Look\n  about: Rome",
      "- cron: \"* * * * *\"\n  text: Call",
      "- at: soon\n  text: Call"
    ].each do |entry|
      it "does not understand #{entry.inspect}" do
        assert_nil(Lyre::Reminders::Format.load(entry))
      end
    end

    it "reads what it has written" do
      reminders = [
        Reminders.build(at: Time.new(2027, 1, 8, 9, 0, 0, "+01:00"), text: "Call:\n\n- \"Bob\""),
        Reminders.build(cron: "0 19 * * 0", prompt: "Look"),
        Reminders.build(cron: "0 19 * * 0", text: "How was it?", about: "We fly to Rome")
      ]

      assert_equal(reminders, reminders.map { |one| Lyre::Reminders::Format.load(Lyre::Reminders::Format.dump(one)) })
    end
  end
end
