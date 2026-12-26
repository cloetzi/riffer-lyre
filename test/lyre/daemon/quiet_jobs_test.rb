# frozen_string_literal: true

require "test_helper"
require "support/jobs"
require "tmpdir"

describe Lyre::Daemon::QuietJobs do
  let(:dir) { Dir.mktmpdir }
  let(:last_runs) { Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir)) }
  let(:now) { Time.utc(2026, 12, 26, 9, 30) }
  let(:channels) { [] }
  let(:jobs) {
    timetable = Lyre::Schedule::Timetable.new(last_runs) { [Jobs.build(name: "check", cron: "*/30 * * * *")] }
    clock = -> { now }
    Lyre::Daemon::QuietJobs.new(timetable, last_runs, {"matrix" => nil}, clock:, log: -> (_line) { }) do |channel|
      channels << channel
      nil
    end
  }

  before { last_runs.watch(["check"], now - 1) }

  after { FileUtils.remove_entry(dir) }

  describe "#let_run" do
    it "sets the time that its jobs are due at" do
      jobs.let_run(now)

      assert_equal([1, 0], [jobs.due(now).size, jobs.tap { |quiet| quiet.let_run(now - 1) }.due(now).size])
    end
  end

  describe "#due" do
    it "gives nothing before the jobs of the chat had their turn" do
      assert_empty(jobs.due(now))
    end

    it "gives a run of its own for each job that is due" do
      jobs.let_run(now)

      assert_equal([["check-#{now.to_i}"], ["matrix"]], [jobs.due(now).map(&:id), channels])
    end
  end

  describe "#next_at" do
    it "is the next time that a job runs" do
      assert_equal(now + 1800, jobs.next_at)
    end
  end
end
