# frozen_string_literal: true

require "test_helper"

describe Lyre::Reminders::Repetition do
  let(:now) { Time.new(2027, 1, 30, 10) }

  describe ".spoken" do
    ["friday 09:00", "every month", "every tomorrow 09:00", "0 9 * * *"].each do |text|
      it "makes no cron line of #{text.inspect}" do
        assert_nil(Lyre::Reminders::Repetition.spoken(text, now))
      end
    end

    it "makes a cron line of plain words" do
      texts = ["every hour", "Every day 07:30", "every weekday at 8", "every sunday, 19:00", "every friday"]

      assert_equal(
        ["0 * * * *", "30 7 * * *", "0 8 * * 1-5", "0 19 * * 0", "0 9 * * 5"],
        texts.map { |text| Lyre::Reminders::Repetition.spoken(text, now) }
      )
    end

    it "makes a cron line for every second day, from the next time on and past the end of a month" do
      times = ["every other day 20:00", "every 2 days at 8"].map do |text|
        cron = Lyre::Reminders::Repetition.spoken(text, now)
        Array
          .new(3)
          .reduce([now]) { |found, _|
            [*found, Lyre::Schedule.next_time(cron, nil, after: found.last)]
          }
          .drop(1)
      end

      assert_equal(
        [["01-30 20:00", "02-01 20:00", "02-03 20:00"], ["01-31 08:00", "02-02 08:00", "02-04 08:00"]],
        times.map { |found| found.map { |time| time.strftime("%m-%d %R") } }
      )
    end

    it "leaves an hour that does not exist to the check" do
      cron = Lyre::Reminders::Repetition.spoken("every day 25:00", now).to_s

      refute_nil(Lyre::Reminders::Repetition.problem(cron))
    end
  end

  describe ".problem" do
    it "refuses what is no cron line" do
      assert_equal(
        "\"when\" must be a cron line with five fields, such as \"30 7 * * *\"",
        Lyre::Reminders::Repetition.problem("every day")
      )
    end

    ["*/14 * * * *", "0,5 9 1 1 *", "0,50 9-10 * * *", "0,50 * * * *", "50,0 23,0 * * *"].each do |cron|
      it "refuses #{cron.inspect}, because it runs too often" do
        assert_equal(
          "a reminder may not run more often than every 15 minutes",
          Lyre::Reminders::Repetition.problem(cron)
        )
      end
    end

    it "accepts every 15 minutes and anything slower" do
      assert_equal(
        [nil] * 3,
        ["*/15 * * * *", "0 19 * * 0", "0,50 9 * * *"].map { |cron|
          Lyre::Reminders::Repetition.problem(cron)
        }
      )
    end
  end

  describe ".job" do
    it "is a quiet job in local time" do
      job = Lyre::Reminders::Repetition.job("reminder-1", "0 9 * * *", "Look", "matrix")

      assert_equal(
        ["0 9 * * *", "Look", "matrix", nil, true],
        [job.cron, job.prompt, job.channel, job.timezone, job.quiet]
      )
    end
  end
end
