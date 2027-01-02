# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/saved_episode"
require "tmpdir"

describe Lyre::Background do
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { Lyre::State::Sessions.new(dir, Lyre::State::WriteLock.new(dir)) }
  let(:media_dir) { FileUtils.mkdir_p(File.join(dir, "media")).first }
  let(:media) { Lyre::State::Media.new(media_dir, Lyre::State::WriteLock.new(dir)) }
  let(:now) { [Time.utc(2026, 1, 2)] }
  let(:clock) { -> { now.last } }
  let(:log) { [] }
  let(:events) { Queue.new }
  let(:waiting) { [] }
  let(:source) { build_source(waiting) }
  let(:conversations) { build_conversations }
  let(:background) { build_background(conversations:) }

  after { FileUtils.remove_entry(dir) }

  def build_conversations
    settings = Lyre::Config::Episodes.new(idle_hours: 4, carry_messages: 6, max_tokens: 24_000)
    Lyre::State::Conversations.new(sessions, media:, settings:, fingerprint: "one", clock:)
  end

  def build_background(sources: [source], conversations: build_conversations, **)
    Lyre::Background.new(conversations, sources, clock:, log: -> (line) { log << line }, **)
  end

  def fill_episode
    SavedEpisode.start(sessions)
    conversations.episodes("room").close("full")
  end

  def finish_review = conversations.mark_reviewed(conversations.awaited("room"), "done", [])

  def add_endless_work(id)
    cancelled = Queue.new
    add_work(id) do
      yield if block_given?
      cancelled.pop
    end

    waiting.last.define_singleton_method(:cancel) { cancelled << true }
  end

  def build_source(waiting, next_at: nil)
    source = Object.new
    source.define_singleton_method(:due) { |_now| waiting.dup }
    source.define_singleton_method(:next_at) { next_at }
    source
  end

  def add_work(id, &run)
    work = Object.new
    recorded = events
    queue = waiting
    work.define_singleton_method(:id) { id }
    work.define_singleton_method(:run) do
      recorded << [id, :run]
      run&.call
      queue.delete(self)
    end

    work.define_singleton_method(:cancel) { recorded << [id, :cancel] }
    work.define_singleton_method(:give_up) do
      recorded << [id, :give_up]
      queue.delete(self)
    end

    waiting << work
  end

  def later(seconds) = now << (now.last + seconds)

  def recorded = Array.new(events.size) { events.pop }

  def next_event = events.pop(timeout: 10)

  describe "#start" do
    it "says that it ended by itself" do
      source.define_singleton_method(:due) { |_now| raise KeyError }
      background.start(broken: events.method(:<<).to_proc)

      assert_equal("background work: ended by KeyError", next_event)
    end

    it "runs what is due as soon as every room is quiet" do
      %w[one two].each { |room| background.busy(room) }
      background.start(broken: events.method(:<<).to_proc)
      add_work("review")
      background.idle("one")
      events << :one_room_is_quiet
      background.idle("two")

      assert_equal([:one_room_is_quiet, ["review", :run]], [next_event, next_event])
    ensure
      background.close
    end
  end

  describe "#busy" do
    it "cancels the work that runs, which is done again when the room is quiet" do
      interruptions = [-> { background.busy("room") }]
      add_work("review") do
        interruption = interruptions.shift
        interruption&.call
        raise IOError if interruption
      end

      2.times do
        background.run_due
        background.idle("room")
      end

      assert_equal([[["review", :run], ["review", :cancel], ["review", :run]], []], [recorded, log])
    end

    it "does not cancel the review of a full episode for a message in its own room" do
      fill_episode
      add_work("a") do
        background.busy("room")
        finish_review
      end

      background.run_due

      assert_equal([["a", :run]], recorded)
    end
  end

  describe "#settle" do
    def settle(stopped: -> { false }) = background.settle("room", stopped:)

    def settle_beside_work(**)
      background.start(broken: events.method(:<<).to_proc)
      settle(**)
    ensure
      background.close
    end

    before { background.busy("room") }

    it "waits for nothing when the last episode was not full" do
      add_work("a")
      settle_beside_work

      assert_empty(recorded)
    end

    it "waits until the review of the full episode is done, and no other work starts" do
      fill_episode
      add_work("other")
      add_work("a") { finish_review }
      settle_beside_work

      assert_equal([["a", :run]], recorded)
    end

    it "does not wait while another room is busy" do
      fill_episode
      add_work("a")
      background.busy("other")
      settle_beside_work

      assert_empty(recorded)
    end

    it "ends when a message arrives in another room, which cancels the review" do
      fill_episode
      add_endless_work("a") { background.busy("other") }
      settle_beside_work

      assert_equal([["a", :run]], recorded)
    end

    it "ends when the review fails" do
      fill_episode
      add_work("a") { raise IOError }
      settle_beside_work

      assert_equal(["background work: IOError"], log)
    end

    it "ends when the owner says stop" do
      fill_episode
      stopped = false
      add_endless_work("a") do
        stopped = true
        background.recheck
      end

      settle_beside_work(stopped: -> { stopped })

      assert_equal([["a", :run]], recorded)
    end

    it "ends when the background work closes" do
      fill_episode
      add_endless_work("a")
      background.start(broken: events.method(:<<).to_proc)
      settling = Thread.new { settle }
      next_event
      background.close

      assert_same(settling, settling.join(10))
    end

    it "cancels a review that takes too long, which starts again only when the room is quiet" do
      fill_episode
      impatient = build_background(conversations:, settle_seconds: 0)
      add_endless_work("a")
      impatient.start(broken: events.method(:<<).to_proc)
      started = next_event
      impatient.busy("room")
      impatient.settle("room", stopped: -> { false })
      impatient.close

      assert_equal([["a", :run], []], [started, recorded])
    end
  end

  describe "#make_way_for" do
    def run_and_make_way
      jobs = []
      urgent = build_source(jobs)
      background = build_background(sources: [urgent, source])
      yield(background, urgent, jobs)
      background.run_due
      recorded
    end

    it "does nothing while nothing runs" do
      assert_empty(run_and_make_way { |background, urgent, _jobs| background.make_way_for(urgent) })
    end

    it "cancels the work of another source only when something is due" do
      events = run_and_make_way do |background, urgent, jobs|
        add_work("review") do
          background.make_way_for(urgent)
          jobs << waiting.first
          background.make_way_for(urgent)
          jobs.clear
        end
      end

      assert_equal([["review", :run], ["review", :cancel]], events)
    end

    it "lets the work of the same source run" do
      events = run_and_make_way do |background, _urgent, _jobs|
        add_work("one") { background.make_way_for(source) }
      end

      assert_equal([["one", :run]], events)
    end
  end

  describe "#close" do
    it "does nothing when it was never started" do
      assert_nil(background.close)
    end

    it "cancels the work that runs and starts no other" do
      go_on = Queue.new
      add_work("first") { go_on.pop }
      waiting.first.define_singleton_method(:cancel) { go_on << true }
      add_work("second")
      background.start(broken: events.method(:<<).to_proc)
      started = next_event
      background.close

      assert_equal([["first", :run], []], [started, recorded])
    end

    it "ends work that does not stop" do
      add_work("review") { Queue.new.pop }
      background.start(broken: events.method(:<<).to_proc)
      next_event
      background.close(seconds: 0)

      assert_equal([["review", :cancel]], recorded)
    end
  end

  describe "#run_due" do
    it "starts nothing while a room is busy" do
      add_work("review")
      background.busy("room")
      background.run_due

      assert_empty(recorded)
    end

    it "closes an episode when its quiet hours are over, also after a restart" do
      SavedEpisode.start(sessions)
      states = [(4 * 3600) - 1, 1].map do |seconds|
        later(seconds)
        build_background.run_due
        SavedEpisode.closings(sessions)
      end

      assert_equal([[], ["quiet"]], states)
    end

    it "does one piece of work after the other" do
      %w[first second].each { |id| add_work(id) }
      background.run_due

      assert_equal([["first", :run], ["second", :run]], recorded)
    end

    it "logs only the class of an error and goes on with the next work" do
      add_work("first") { raise IOError, "secret" }
      add_work("second")
      background.run_due

      assert_equal([[["first", :run], ["second", :run]], ["background work: IOError"]], [recorded, log])
    end

    it "tries failed work again three times with growing pauses, and then gives up" do
      add_work("review") { raise IOError }
      tries = [0, 59, 1, 599, 1, 3599, 1].map do |seconds|
        later(seconds)
        background.run_due
        recorded.map(&:last)
      end

      assert_equal([[:run], [], [:run], [], [:run], [], %i[run give_up]], tries)
    end

    it "counts the failures from the start after work that succeeded" do
      results = [true, false, true]
      add_work("job") { raise IOError if results.shift }
      job = waiting.first
      background.run_due
      later(60)
      background.run_due
      waiting << job
      background.run_due

      assert_in_delta(60.0, background.seconds_to_wait)
    end
  end

  describe "#seconds_to_wait" do
    it "is nothing while a room is busy, because only its end changes that" do
      background.busy("room")

      assert_nil(background.seconds_to_wait)
    end

    it "is zero when work is due" do
      add_work("review")

      assert_in_delta(0.0, background.seconds_to_wait)
    end

    it "is at most a minute, so that a changed clock is noticed" do
      assert_in_delta(60.0, background.seconds_to_wait)
    end

    it "lasts until the quiet hours are over" do
      SavedEpisode.start(sessions)
      later((4 * 3600) - 5)

      assert_in_delta(5.0, background.seconds_to_wait)
    end

    it "is never below zero" do
      SavedEpisode.start(sessions)
      later(5 * 3600)

      assert_in_delta(0.0, background.seconds_to_wait)
    end

    it "lasts until a source has work again" do
      assert_in_delta(7.0, build_background(sources: [build_source([], next_at: now.last + 7)]).seconds_to_wait)
    end

    it "lasts until failed work is tried again" do
      add_work("review") { raise IOError }
      background.run_due
      later(20)

      assert_in_delta(40.0, background.seconds_to_wait)
    end
  end
end
