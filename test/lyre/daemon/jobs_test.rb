# frozen_string_literal: true

require "test_helper"
require "support/jobs"
require "tmpdir"

describe Lyre::Daemon::Jobs do
  let(:dir) { Dir.mktmpdir }
  let(:last_runs) { Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir)) }
  let(:now) { [Time.utc(2026, 12, 26, 7, 29, 30)] }
  let(:log) { [] }
  let(:asked) { Queue.new }

  before { last_runs.watch(["brief"], now.last) }

  after { FileUtils.remove_entry(dir) }

  def router(started: true)
    router = Object.new
    seen = asked
    router.define_singleton_method(:run) do |id, text, source:|
      seen << [id, text, source]
      started
    end

    router
  end

  def build(router = self.router(), jobs: [Jobs.build], next_quiet: nil)
    quiet = Object.new
    quiet.define_singleton_method(:next_at) { next_quiet }
    order = steps
    quiet.define_singleton_method(:let_run) { |time| order << [:let_run, time] }
    background = Object.new
    background.define_singleton_method(:make_way_for) { |source| order << [:make_way_for, source.equal?(quiet)] }
    Lyre::Daemon::Jobs.new(
      Lyre::Schedule::Timetable.new(jobs, last_runs),
      last_runs,
      {"matrix" => router},
      quiet:,
      background:,
      clock: -> { now.last },
      log: log.method(:<<).to_proc
    )
  end

  def steps = @steps ||= []

  describe "#start" do
    it "runs a job that is due without being asked, until it is closed" do
      now << Time.utc(2026, 12, 26, 7, 30)
      jobs = build
      jobs.start(broken: -> (_problem) { })
      id, = asked.pop(timeout: 10)
      jobs.close

      assert_equal("brief-#{now.last.to_i}", id)
    end

    it "says that it ended by itself" do
      problems = Queue.new
      now << Time.utc(2026, 12, 26, 7, 30)
      build(nil).start(broken: problems.method(:<<).to_proc)

      assert_equal("scheduled jobs: ended by NoMethodError", problems.pop(timeout: 10))
    end
  end

  describe "#run_due" do
    it "starts a job once in the chat, and notes when" do
      now << Time.utc(2026, 12, 26, 7, 30)
      jobs = build
      2.times { jobs.run_due }
      text = Lyre::Schedule::Request.text(Jobs.build, now.last)

      assert_equal(
        [["brief-#{now.last.to_i}", text, "job"], 0, now.last, ["job brief: started"]],
        [asked.pop, asked.size, last_runs.last_at("brief"), log]
      )
    end

    it "logs that nobody has written on the channel yet" do
      now << Time.utc(2026, 12, 26, 7, 30)
      build(router(started: false)).run_due

      assert_equal(["job brief: skipped, because nobody has written on matrix yet"], log)
    end

    it "lets the quiet jobs run once those of the chat are in their queue" do
      now << Time.utc(2026, 12, 26, 7, 30)
      router = Object.new
      order = steps
      router.define_singleton_method(:run) { |*, **| order << :chat }
      build(router).run_due

      assert_equal([:chat, [:let_run, now.last], [:make_way_for, true]], steps)
    end
  end

  describe "#seconds_to_wait" do
    it "lasts until the next job, quiet or not" do
      assert_equal([30.0, 10.0], [build, build(next_quiet: now.last + 10)].map(&:seconds_to_wait))
    end

    it "is at most a minute, so that a changed clock is noticed" do
      assert_equal([60.0, 60.0], [build(jobs: []), build(jobs: [Jobs.build(cron: "0 9 * * *")])].map(&:seconds_to_wait))
    end
  end

  describe "#close" do
    it "ends the thread also while that starts a job" do
      now << Time.utc(2026, 12, 26, 7, 30)
      jobs = nil
      closing = Queue.new
      router = Object.new
      router.define_singleton_method(:run) do |*, **|
        thread = Thread.new { jobs.close }
        sleep(0.001) until thread.stop?
        closing << thread
      end

      jobs = build(router)
      jobs.start(broken: -> (_problem) { })

      refute_nil(closing.pop(timeout: 10).join(10))
    end

    it "does nothing when it was never started" do
      assert_nil(build.close)
    end
  end
end
