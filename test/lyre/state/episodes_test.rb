# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/owner_prompt"
require "support/scripted_provider"
require "support/time_stamps"
require "tmpdir"

describe Lyre::State::Episodes do
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { Lyre::State::Sessions.new(dir, Lyre::State::WriteLock.new(dir)) }
  let(:now) { [Time.new(2026, 1, 2, 3, 4, 5.678r, "+01:00")] }
  let(:closed) { [] }
  let(:episodes) { opened }

  before { ScriptedProvider.answer_with }

  after do
    ScriptedProvider.unregister
    FileUtils.remove_entry(dir)
  end

  def opened(fingerprint: "one", carry_messages: 6)
    settings = Lyre::Config::Episodes.new(idle_hours: 4, carry_messages:, max_tokens: 24_000)
    Lyre::State::Episodes.new(
      "room",
      sessions:,
      settings:,
      fingerprint:,
      clock: lambda {
        now.last
      },
      closed: closed.method(:<<).to_proc
    )
  end

  def start(episodes = self.episodes())
    runtime = Riffer::Rig::Runtime.new("scripted/model", cwd: "/profile")
    episodes.start(runtime, episodes.carried)
    runtime.id
  end

  def say(text, episodes = self.episodes())
    episodes.save(Riffer::Messages::User.new(text), OwnerPrompt.build(text))
  end

  def later(hours, seconds = 0) = now << (now.last + (hours * 3600) + seconds)

  def said(entries)
    Lyre::State::Transcript.messages_in(entries).map { |entry| TimeStamps.remove(entry.message.fetch(:content)) }
  end

  def saved = sessions.read(episodes.id)

  it "has no episode at first" do
    assert_equal([false, nil, nil, []], [episodes.open?, episodes.id, episodes.over, episodes.entries])
  end

  describe "#previous" do
    it "is the episode before the open one" do
      first = start
      episodes.close("quiet")
      closed = episodes.previous
      start

      assert_equal([first, first], [closed, episodes.previous])
    end
  end

  describe "#awaited" do
    it "is nothing for an episode that was closed for another reason" do
      start
      episodes.close("quiet")

      assert_nil(episodes.awaited)
    end

    it "is the episode that was full, until the next one starts, also after a restart" do
      first = start
      episodes.close("full")
      awaited = [episodes, opened].map { |each| each.awaited.id }
      start

      assert_equal([[first, first], nil], [awaited, episodes.awaited])
    end
  end

  describe "#full?" do
    it "is so only above the limit of the profile" do
      assert_equal([false, true], [24_000, 24_001].map { |tokens| episodes.full?(tokens) })
    end
  end

  describe "#over" do
    before do
      start
      say("First")
    end

    it "is nothing for an episode that is closed" do
      episodes.close("quiet", carry: [])
      later(5)

      assert_nil(episodes.over)
    end

    it "is nothing before the quiet hours are over, counted from the last message" do
      later(4, -1)
      say("Second")
      later(4, -1)

      assert_nil(episodes.over)
    end

    it "is quiet after the quiet hours, whatever Lyre noted or a job asked since" do
      later(4)
      episodes.save(Riffer::Messages::User.new("Brief"), OwnerPrompt.build("Brief", source: "job"))
      episodes.note("I was away.")

      assert_equal("quiet", episodes.over)
    end

    it "is quiet when the quiet hours passed during a restart" do
      later(4)

      assert_equal("quiet", opened.over)
    end

    it "is changed when the profile is another one after a restart" do
      assert_equal([nil, "changed"], [opened.over, opened(fingerprint: "two").over])
    end
  end

  describe "#quiet_at" do
    it "is nothing without an open episode" do
      assert_nil(episodes.quiet_at)
    end

    it "is the quiet hours after the last message" do
      start
      say("First")

      assert_equal(now.last + (4 * 3600), episodes.quiet_at)
    end
  end

  describe "#workspace" do
    it "is nothing before the first episode" do
      assert_equal([nil, nil], [episodes.workspace, episodes.live_workspace])
    end

    it "is a new one after every end but a full one, also after a restart" do
      first = start
      episodes.close("full")
      waiting = [episodes, opened].map(&:live_workspace)
      start
      goes_on = [episodes, opened].map(&:live_workspace)
      episodes.close("quiet")
      over = [episodes, opened].map(&:live_workspace)
      last = start

      assert_equal(
        [[first] * 2, [first] * 2, [nil] * 2, [last] * 2],
        [waiting, goes_on, over, [episodes, opened].map(&:live_workspace)]
      )
    end

    it "is a new one when the chat was quiet after a full episode" do
      start
      episodes.close("full")
      later(5)
      over = [episodes, opened].map(&:live_workspace)
      last = start

      assert_equal([[nil, nil], last], [over, episodes.workspace])
    end
  end

  describe "#close" do
    it "does nothing before the first episode" do
      episodes.close("quiet")

      assert_equal([[], nil], [closed, episodes.id])
    end

    it "goes on from what was saved unless told otherwise" do
      start
      say("First")
      episodes.close("quiet")

      assert_equal(["First"], said(episodes.carried))
    end

    it "tells which episode was closed" do
      id = start
      episodes.close("quiet")

      assert_equal([id], closed.map(&:id))
    end

    it "saves the time and the reason, and takes the messages for the next episode" do
      start
      say("First")
      episodes.close("full", carry: [])

      assert_equal(
        [Lyre::State::Closing.new(reason: "full", recorded_at: "2026-01-02T02:04:05.678Z"), false, []],
        [saved.last, episodes.open?, episodes.carried]
      )
    end
  end

  describe "#erased" do
    it "takes what the next episode starts with from what is saved now" do
      id = start
      say("Hello")
      episodes.close("quiet")
      File.write(File.join(dir, "#{id}.jsonl"), File.read(File.join(dir, "#{id}.jsonl")).gsub("Hello", "[deleted]"))
      episodes.erased

      assert_equal(["[deleted]"], said(episodes.carried))
    end

    it "ends an open episode" do
      start
      episodes.erased

      refute_predicate(episodes, :open?)
    end
  end

  describe "#carry" do
    it "replaces what the next episode starts with" do
      start
      say("First")
      episodes.close("quiet", carry: episodes.entries)
      episodes.carry([])

      assert_empty(episodes.carried)
    end
  end

  describe "#start" do
    it "saves the session, its conversation, the episode before it and the carried messages at once" do
      first = start
      say("First")
      episodes.close("quiet", carry: episodes.entries)
      header, episode, *carried = sessions.read(start)

      assert_equal(
        [header.id, "/profile", "scripted/model", "room", first, "one", ["First"]],
        [
          episode.id,
          header.cwd,
          header.model,
          episode.conversation,
          episode.previous,
          episode.fingerprint,
          said(carried)
        ]
      )
    end

    it "keeps the time when a carried message was written" do
      start
      say("First")
      later(5)
      episodes.close("quiet", carry: episodes.entries)

      assert_equal("2026-01-02T02:04:05.678Z", sessions.read(start).last.recorded_at)
    end

    it "loses no message when a crash cut off the start of the next episode" do
      first = start
      say("First")
      episodes.close("quiet", carry: episodes.entries)
      File.write(File.join(dir, "b.jsonl.new"), "{\"type\":\"header\",\"id\":\"b\"")
      restarted = opened

      assert_equal([false, first, ["First"]], [restarted.open?, restarted.id, said(restarted.carried)])
    end

    it "carries only as many messages as the profile says" do
      episodes = opened(carry_messages: 1)
      start(episodes)
      %w[First Second].each { |text| say(text, episodes) }

      assert_equal(["Second"], said(episodes.carried))
    end
  end

  describe "#save" do
    it "saves the message with its source and its time" do
      start
      say("First")
      entry = saved.last

      assert_equal(
        [{role: "user", content: "First", source: "owner", ref: "First"}, "2026-01-02T02:04:05.678Z"],
        [entry.message, entry.recorded_at]
      )
    end
  end

  describe "#say" do
    it "saves the text as the words of the job" do
      start
      episodes.say("Call.", job: "garage")

      assert_equal({role: "assistant", content: "Call.", source: "job", job: "garage"}, saved.last.message)
    end

    it "does not keep the episode open" do
      start
      later(4)
      episodes.say("Call.", job: "garage")
      later(0, 1)

      assert_equal(%w[quiet quiet], [episodes.over, opened.over])
    end
  end

  describe "#note" do
    it "saves nothing before the first episode" do
      episodes.note("I was away.")

      assert_empty(sessions.list)
    end

    it "saves the line in the open episode" do
      start
      episodes.note("Stopped.")

      assert_equal(Lyre::State::Line.new(text: "Stopped.", recorded_at: "2026-01-02T02:04:05.678Z"), saved.last)
    end

    it "carries a line that came after the episode was closed" do
      start
      say("First")
      episodes.close("full", carry: episodes.entries)
      episodes.note("Too long.")

      assert_equal([["First", "Too long."]] * 2, [said(episodes.carried), said(opened.carried)])
    end
  end

  describe "#withdraw" do
    it "takes the message out of the episode" do
      start
      %w[First Second].each { |text| say(text) }
      episodes.withdraw("First")

      assert_equal(["Second"], said(episodes.entries))
    end
  end
end
