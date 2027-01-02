# frozen_string_literal: true

require "test_helper"
require "support/reminders"

describe Lyre::Reminders::Words do
  describe ".line" do
    it "says when, with the weekday, and what" do
      now = Time.utc(2027, 1, 5)
      lines = Lyre::TimeZone.use("Europe/Zurich") do
        reminders = [
          Reminders.build(at: Time.new(2027, 1, 8, 9, 0, 0, "+01:00"), text: "Call the garage."),
          Reminders.build(cron: "0 19 * * 0", prompt: "Look at my calendar."),
          Reminders.build(cron: Lyre::Reminders::Repetition.spoken("every other day 20:00", now), text: "Water it.")
        ]
        reminders.map { |reminder| Lyre::Reminders::Words.line(reminder, now) }
      end

      assert_equal(
        [
          "Friday, 8 January, 09:00: Call the garage.",
          "Again and again (0 19 * * 0), next on Sunday, 10 January, 19:00: I will do this: Look at my calendar.",
          "Again and again (every other day), next on Tuesday, 5 January, 20:00: Water it."
        ],
        lines
      )
    end
  end
end
