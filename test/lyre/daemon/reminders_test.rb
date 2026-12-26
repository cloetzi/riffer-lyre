# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/reminders"
require "tmpdir"

describe Lyre::Daemon::Reminders do
  let(:folder) { LearnedFolder.new }
  let(:dir) { Dir.mktmpdir }
  let(:last_runs) { Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir)) }
  let(:saved) { Lyre::Reminders.new(folder.learned) }
  let(:sent) { [] }
  let(:log) { [] }
  let(:at) { Time.utc(2027, 1, 8, 9) }

  after do
    folder.remove
    FileUtils.remove_entry(dir)
  end

  def router(room)
    router = Object.new
    recorded = sent
    router.define_singleton_method(:last_room) { room }
    router.define_singleton_method(:say) { |id, text, job:| recorded << [id, text, job] }
    router.define_singleton_method(:run) { |id, text, source:| recorded << [id, text, source] }
    router
  end

  def build(on: true, room: "!home")
    log = self.log.method(:<<).to_proc
    reminders = Lyre::Daemon::Reminders.new(saved, last_runs, {"matrix" => router(room)}, on:, log:)
    reminders.read
    last_runs.watch(reminders.names, at - 60)
    reminders
  end

  def add(**) = saved.add(Reminders.build(**), episode: "a")

  def named(index = 0) = "reminder-#{saved.all.fetch(index).id}"

  def run_at(time, **) = Lyre::TimeZone.use("UTC") { build(**).run_due(time) }

  describe "#names" do
    it "names the ones that repeat, whose last run counts" do
      add(at:, text: "Call")
      add(cron: "0 9 * * *", text: "Eat")

      assert_equal([named(1)], build.names)
    end

    it "is empty when reminders are off" do
      add(cron: "0 9 * * *", text: "Eat")

      assert_empty(build(on: false).names)
    end
  end

  describe "#quiet_jobs" do
    it "has each prompt that repeats, and when to stay silent" do
      add(cron: "0 9 * * *", text: "Eat")
      add(cron: "0 * * * *", prompt: "Is the parcel there?")
      add(at:, prompt: "Look")

      assert_equal(
        [[named(1), "Is the parcel there?\n\nIf there is nothing to tell the owner, answer only NOTHING.", true]],
        build.quiet_jobs.map { |job| [job.name, job.prompt, job.quiet] }
      )
    end
  end

  describe "#run_due" do
    it "keeps everything until the owner has written on the channel" do
      add(at:, text: "Call")
      run_at(at, room: nil)

      assert_equal([[], 1], [sent, saved.all.size])
    end

    it "sends a text at its time and then removes it" do
      add(at:, text: "Call")
      id = named
      run_at(at - 1)
      before = sent.dup
      run_at(at)

      assert_equal([[], [["#{id}-#{at.to_i}", "Call", id]], []], [before, sent, saved.all])
    end

    it "starts a turn for a check-in, because its question depends on what the owner said since" do
      add(at:, text: "How was it?", about: "We fly to Rome")
      prompt = Lyre::Reminders::Contents.prompt(saved.all.first.reminder)
      expected = Lyre::TimeZone.use("UTC") { Lyre::Schedule::Request.text(named, prompt, at) }
      run_at(at)

      assert_equal([[expected, "job"]], sent.map { |_id, *rest| rest })
    end

    it "says for when a text was meant that comes late" do
      add(at:, text: "Call")
      run_at(at + 7200)

      assert_equal("Friday, 8 January, 09:00: Call", sent.first.fetch(1))
    end

    it "starts a turn for a prompt, also a late one" do
      add(at:, prompt: "Look at my calendar")
      add(at: at - 7200, prompt: "Look at my mail")
      late = "Look at my mail\n\nThis was meant for Friday, 8 January, 07:00, but could not run then."
      expected = ["Look at my calendar", late].map.with_index { |prompt, index|
        Lyre::TimeZone.use("UTC") { Lyre::Schedule::Request.text(named(index), prompt, at) }
      }
      run_at(at)

      assert_equal(expected.map { |text| [text, "job"] }, sent.map { |_id, *rest| rest })
    end

    it "sends a text that repeats each time, and keeps it" do
      add(cron: "0 9 * * *", text: "Eat")
      2.times { run_at(at) }

      assert_equal([[["#{named}-#{at.to_i}", "Eat", named]], ["#{named}: started"]], [sent, log])
    end
  end

  describe "#next_at" do
    it "is the first time that comes, and not one that is over" do
      add(at: at + 60, text: "Call")
      add(at: at - 60, text: "Late")
      add(cron: "0 9 * * *", text: "Eat")
      times = Lyre::TimeZone.use("UTC") { [at - 1, at, at + 60].map { |now| build.next_at(now) } }

      assert_equal([at, at + 60, at + 86_400], times)
    end
  end
end
