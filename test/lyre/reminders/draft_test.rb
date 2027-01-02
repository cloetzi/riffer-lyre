# frozen_string_literal: true

require "test_helper"
require "support/reminders"

describe Lyre::Reminders::Draft do
  let(:now) { Time.utc(2027, 1, 5, 9) }
  let(:old) { Reminders.build(at: Time.utc(2027, 1, 8, 9), text: "Call the garage.") }

  def build(old = nil, time: nil, what: nil, task: nil)
    Lyre::TimeZone.use("UTC") { Lyre::Reminders::Draft.build(old, time:, what:, task:, now:) }
  end

  describe ".build" do
    form = "\"when\" must be a time that exists, in one of these forms, always in English: " \
      "#{Lyre::Reminders::Draft::FORMS}; call this tool again with one of them"
    [
      [{what: "Call"}, "\"when\" is needed; call this tool again with it"],
      [{time: "Freitag", what: "Call"}, form],
      [{time: "2027-02-30 09:00", what: "Call"}, form],
      [{time: "next month", what: "Call"}, form],
      [
        {time: "next Friday 09:00", what: "Call"},
        "\"next Friday 09:00\" can mean two days. Do not ask, because the owner sees the date: call this tool " \
          "again with \"when\" \"2027-01-08 09:00\", the coming Friday, or with \"2027-01-15 09:00\" if they " \
          "clearly mean the one after"
      ],
      [{time: "2027-01-05 09:00", what: "Call"}, "that time is over: it is 2027-01-05 09:00 +00:00 now"],
      [{time: "* * * * *", what: "Call"}, "a reminder may not run more often than every 15 minutes"],
      [{time: "20m"}, "\"what\" is needed; call this tool again with it"]
    ].each do |arguments, problem|
      it "refuses #{arguments}" do
        assert_equal([nil, problem], build(**arguments))
      end
    end

    it "takes each way to say when, and a message unless it is a task" do
      assert_equal(
        [
          Reminders.build(at: Time.utc(2027, 1, 8, 9), text: "Call"),
          Reminders.build(at: Time.utc(2027, 1, 5, 9, 20), prompt: "Look"),
          Reminders.build(cron: "0 19 * * 0", text: "Call"),
          Reminders.build(at: Time.utc(2027, 1, 8, 9), text: "Call"),
          Reminders.build(cron: "0 7 * * *", text: "Call")
        ],
        [
          {time: "2027-01-08 09:00", what: "Call"},
          {time: "20m", what: "Look", task: true},
          {time: "0 19 * * 0", what: "Call", task: false},
          {time: "friday 09:00", what: "Call"},
          {time: "every day 07:00", what: "Call"}
        ].map { |arguments| build(**arguments).first }
      )
    end

    it "takes \"next\" for the coming day when that is in the next week" do
      reminder, = build(time: "next monday 09:00", what: "Call")

      assert_equal(Time.utc(2027, 1, 11, 9), reminder.at)
    end

    it "shows a time with another offset as the owner's" do
      reminder, = build(time: "2027-01-08 09:00 +05:00", what: "Call")

      assert_equal("Friday, 8 January, 04:00: Call", Lyre::Reminders::Words.line(reminder, now))
    end

    it "keeps the words that a check-in is about, unless it becomes a task" do
      check_in = old.with(about: "The car makes a noise")

      assert_equal(
        ["The car makes a noise", nil],
        [build(check_in, what: "Is it fixed?"), build(check_in, task: true)].map { |reminder, _problem|
          reminder.about
        }
      )
    end

    it "keeps what a change leaves out" do
      weekly = Reminders.build(cron: "0 19 * * 0", prompt: "Look")

      assert_equal(
        [
          Reminders.build(at: old.at, prompt: old.text),
          Reminders.build(cron: "0 9 * * *", text: old.text),
          Reminders.build(at: Time.utc(2027, 1, 5, 10), prompt: "Look"),
          Reminders.build(cron: "0 19 * * 0", prompt: "See")
        ],
        [
          build(old, task: true),
          build(old, time: "0 9 * * *"),
          build(weekly, time: "1h"),
          build(weekly, what: "See")
        ].map(&:first)
      )
    end
  end
end
