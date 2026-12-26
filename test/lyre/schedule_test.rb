# frozen_string_literal: true

require "test_helper"
require "support/profile_folder"

describe Lyre::Schedule do
  let(:folder) { ProfileFolder.new }

  after { folder.remove }

  def load(text, timezone: nil)
    folder.write("schedule.yml", text)
    Lyre::Schedule.load(Lyre::Profile.new(folder.path), channels: ["matrix"], timezone:)
  end

  def problems(text) = load(text).last.map { |problem| problem.delete_prefix("example/schedule.yml: ") }

  def job(cron, timezone)
    load(ProfileFolder::JOB.sub("30 7 * * *", cron), timezone:).first.jobs.fetch(0)
  end

  def runs(job, after, count)
    Enumerator.produce(after) { |time| Lyre::Schedule.next_run(job, after: time) }.take(count + 1).drop(1).map(&:utc)
  end

  describe ".load" do
    it "finds no jobs without the file" do
      assert_equal(
        [Lyre::Schedule::EMPTY, []],
        Lyre::Schedule.load(Lyre::Profile.new(folder.path), channels: [], timezone: nil)
      )
    end

    it "finds no jobs in a file with only comments" do
      assert_equal([[], []], [load("# nothing yet").first.jobs, problems("# nothing yet")])
    end

    {
      "name: brief" => ["must be a list of jobs"],
      "- brief" => ["job 1 must be a mapping with a \"name\""],
      "- cron: * * * * *" => [
        "invalid YAML in line 1: did not find expected alphabetic or numeric character"
      ],
      "- name: &a b\n  cron: *a" => [
        "may hold only plain texts, numbers and lists; put a text that looks like a date in quotes"
      ],
      "- name: 2026-01-01" => [
        "may hold only plain texts, numbers and lists; put a text that looks like a date in quotes"
      ],
      "- {}" => %w[name cron prompt channel].map { |key| "job 1 has no \"#{key}\"" },
      "#{ProfileFolder::JOB}  model: a/b" => ["job \"morning-brief\" has an unknown key \"model\""],
      ProfileFolder::JOB.sub("matrix", "signal") => [
        "job \"morning-brief\" names the channel \"signal\", which is not under \"channels\" in the settings"
      ],
      ProfileFolder::JOB * 2 => ["more than one job is named \"morning-brief\""]
    }.each do |text, expected|
      it "refuses #{text.inspect}" do
        assert_equal(expected, problems(text))
      end
    end

    {
      "name" => [["morning brief"], "must use only letters, digits, \"-\" and \"_\""],
      "cron" => [
        ["every day at noon", "@daily", "* * * *", "0 0 * * * UTC", "61 * * * *", "every day at five pm", 5],
        "must be a cron line with five fields, such as \"30 7 * * *\""
      ],
      "prompt" => [[" ", 5], "must be a text that is not empty"],
      "channel" => [[5], "must be a text that is not empty"],
      "timezone" => [["New York"], "must be the name of a time zone, such as \"America/New_York\""],
      "catch_up" => [
        ["2 hours", 2],
        "must be a number of minutes, hours or days, such as \"30m\", \"2h\" or \"1d\""
      ],
      "quiet" => [["often"], "must be a boolean"]
    }.each do |key, (values, problem)|
      it "refuses a wrong #{key}" do
        entry = Psych.safe_load(ProfileFolder::JOB).fetch(0)
        reported = values.map { |value| problems(JSON.generate([{**entry, key => value}])) }

        assert_equal(
          ["\"#{key}\" #{problem}"],
          reported
            .flatten
            .map { |line|
              line.sub(/\Ajob (?:".+?"|\d+) /, "")
            }
            .uniq
        )
      end
    end

    it "refuses a name that is not a string" do
      assert_equal(["job 1 \"name\" must be a string"], problems(ProfileFolder::JOB.sub("morning-brief", "5")))
    end

    it "fills in what a job leaves out" do
      job = load(ProfileFolder::JOB, timezone: "Asia/Tokyo").first.jobs.fetch(0)

      assert_equal(["Asia/Tokyo", 3600, false], [job.timezone, job.catch_up, job.quiet])
    end

    it "loads what a job names" do
      text = "#{ProfileFolder::JOB}  timezone: Europe/Paris\n  catch_up: 2d\n  quiet: true"

      assert_equal(
        [
          Lyre::Schedule::Job.new(
            name: "morning-brief",
            cron: "30 7 * * *",
            prompt: "What is on today?",
            channel: "matrix",
            timezone: "Europe/Paris",
            catch_up: 172_800,
            quiet: true
          )
        ],
        load(text, timezone: "Asia/Tokyo").first.jobs
      )
    end
  end

  describe ".next_run" do
    it "is nil when the machine doesn't know the time zone" do
      assert_nil(Lyre::Schedule.next_run(job("30 7 * * *", "Mars/Olympus"), after: Time.at(0)))
    end

    it "keeps the time of day when the clocks change" do
      assert_equal(
        [Time.utc(2027, 3, 13, 12, 30), Time.utc(2027, 3, 14, 11, 30)],
        runs(job("30 7 * * *", "America/New_York"), Time.utc(2027, 3, 13), 2)
      )
    end

    it "leaves out a time that the clocks skip" do
      assert_equal(
        [Time.utc(2027, 3, 13, 7, 30), Time.utc(2027, 3, 15, 6, 30)],
        runs(job("30 2 * * *", "America/New_York"), Time.utc(2027, 3, 13), 2)
      )
    end
  end

  describe ".due?" do
    def due?(last_at, now, timezone: "UTC") = Lyre::Schedule.due?(job("30 7 * * *", timezone), last_at:, now:)

    it "is false when the machine doesn't know the time zone" do
      refute(due?(Time.utc(2026, 12, 25, 7, 30), Time.utc(2026, 12, 26, 7, 30), timezone: "Mars/Olympus"))
    end

    it "is false until the time has come" do
      refute(due?(Time.utc(2026, 12, 25, 7, 30), Time.utc(2026, 12, 26, 7, 29, 59)))
    end

    it "is false once the job ran" do
      refute(due?(Time.utc(2026, 12, 26, 7, 30, 1), Time.utc(2026, 12, 26, 7, 30, 2)))
    end

    it "is false when the missed time is longer ago than the job catches up" do
      refute(due?(Time.utc(2026, 12, 20), Time.utc(2026, 12, 26, 8, 30, 1)))
    end

    it "is true from the time on, as long as the job catches up" do
      times = [Time.utc(2026, 12, 26, 7, 30), Time.utc(2026, 12, 26, 8, 29, 59)]

      assert_equal([true, true], times.map { |now| due?(Time.utc(2026, 12, 20), now) })
    end
  end
end
