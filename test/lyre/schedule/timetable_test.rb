# frozen_string_literal: true

require "test_helper"
require "support/jobs"
require "tmpdir"

describe Lyre::Schedule::Timetable do
  let(:dir) { Dir.mktmpdir }
  let(:last_runs) { Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir)) }
  let(:jobs) { [Jobs.build, Jobs.build(name: "check", cron: "0 9 * * *")] }
  let(:timetable) { Lyre::Schedule::Timetable.new(last_runs) { jobs } }

  before { last_runs.watch(%w[brief check], Time.utc(2026, 12, 20)) }

  after { FileUtils.remove_entry(dir) }

  describe "#due" do
    it "leaves out a job that nobody watches yet" do
      timetable = Lyre::Schedule::Timetable.new(last_runs) { [Jobs.build(name: "new")] }

      assert_empty(timetable.due(Time.utc(2026, 12, 26, 8)))
    end

    it "gives a job once, however many of its runs were missed" do
      now = Time.utc(2026, 12, 26, 8)
      before = timetable.due(now)
      last_runs.start("brief", now)

      assert_equal([[jobs.first], []], [before, timetable.due(now)])
    end
  end

  describe "#next_at" do
    it "is the first time after now that a job runs" do
      assert_equal(Time.utc(2026, 12, 26, 9), timetable.next_at(Time.utc(2026, 12, 26, 7, 30)))
    end
  end
end
