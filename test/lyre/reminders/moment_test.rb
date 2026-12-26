# frozen_string_literal: true

require "test_helper"

describe Lyre::Reminders::Moment do
  def in_zurich(&) = Lyre::TimeZone.use("Europe/Zurich", &)

  describe ".parse" do
    [
      "tomorrow",
      "2027-02-30 09:00",
      "2027-13-01 09:00",
      "2027-03-28 02:30"
    ].each do |text|
      it "knows no time for #{text.inspect}" do
        in_zurich { assert_nil(Lyre::Reminders::Moment.parse(text)) }
      end
    end

    it "takes a local time, in the morning unless it says when, and any other with its offset" do
      times = in_zurich do
        ["2027-07-08", "2027-01-08T09:00", "2027-01-08 09:00 +05:00"].map { |text|
          Lyre::Reminders::Moment.parse(text)&.getutc
        }
      end

      assert_equal([Time.utc(2027, 7, 8, 7), Time.utc(2027, 1, 8, 8), Time.utc(2027, 1, 8, 4)], times)
    end
  end

  describe ".spoken" do
    ["next friday", "every friday 09:00", "next friday 09:00", "2027-01-08 09:00", "tomorrow 25:00"].each do |text|
      it "knows no time for #{text.inspect}" do
        assert_nil(Lyre::Reminders::Moment.spoken(text, Time.utc(2027, 1, 5)))
      end
    end

    it "counts the days in local time" do
      late = Time.utc(2027, 1, 5, 23, 30)

      assert_equal(
        "2027-01-06 09:00",
        in_zurich { Lyre::Reminders::Moment.spoken("today 09:00", late)&.strftime("%F %R") }
      )
    end

    it "finds the next such day, which can be today" do
      now = Time.new(2027, 1, 8, 9, 0, 0, "+01:00")
      texts = [
        "today 18:00",
        "today 08:00",
        "tomorrow 9:00",
        "Friday, at 09:01",
        "friday 09:00",
        "thursday 9",
        "monday"
      ]
      times = in_zurich { texts.map { |text| Lyre::Reminders::Moment.spoken(text, now)&.strftime("%m-%d %H:%M") } }

      assert_equal(
        ["01-08 18:00", "01-08 08:00", "01-09 09:00", "01-08 09:01", "01-15 09:00", "01-14 09:00", "01-11 09:00"],
        times
      )
    end
  end

  describe ".after" do
    it "is never earlier than asked, and at a whole minute" do
      now = Time.utc(2027, 1, 8, 9, 0, 1)

      assert_equal(
        [Time.utc(2027, 1, 8, 9, 21), Time.utc(2027, 1, 8, 9, 20), Time.utc(2027, 1, 9, 9, 1)],
        [["20m", now], ["20m", now - 1], ["1d", now]].map { |duration, from|
          Lyre::Reminders::Moment.after(duration, from)
        }
      )
    end
  end

  describe ".dump" do
    it "is read as the same time, also in the hour that comes twice" do
      times = [Time.utc(2027, 10, 31, 0, 30), Time.utc(2027, 10, 31, 1, 30)]
      read = in_zurich do
        times.map { |time| Lyre::Reminders::Moment.parse(Lyre::Reminders::Moment.dump(time.getlocal)) }
      end

      assert_equal(times, read)
    end
  end

  describe ".show" do
    it "has the weekday, and the year only when it is far away" do
      now = Time.utc(2026, 12, 26)
      shown = [2027, 2028].map { |year|
        Lyre::Reminders::Moment.show(Time.new(year, 1, 8, 9, 0, 0, "+01:00"), now)
      }

      assert_equal(["Friday, 8 January, 09:00", "Saturday, 8 January 2028, 09:00"], shown)
    end
  end
end
