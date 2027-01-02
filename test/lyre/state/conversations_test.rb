# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/saved_episode"
require "tmpdir"

describe Lyre::State::Conversations do
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { Lyre::State::Sessions.new(dir, Lyre::State::WriteLock.new(dir)) }
  let(:media_dir) { FileUtils.mkdir_p(File.join(dir, "media")).first }
  let(:media) { Lyre::State::Media.new(media_dir, Lyre::State::WriteLock.new(dir)) }
  let(:now) { [Time.utc(2026, 1, 2)] }
  let(:conversations) { opened }

  after { FileUtils.remove_entry(dir) }

  def opened
    settings = Lyre::Config::Episodes.new(idle_hours: 4, carry_messages: 6, max_tokens: 24_000)
    Lyre::State::Conversations.new(sessions, media:, settings:, fingerprint: "one", clock: -> { now.last })
  end

  def start(id, conversation) = SavedEpisode.start(sessions, id:, conversation:, at: now.last)

  def later(hours) = now << (now.last + (hours * 3600))

  describe "#episodes" do
    it "gives everyone the same episodes of a conversation" do
      assert_same(conversations.episodes("room"), conversations.episodes("room"))
    end

    it "goes on with the saved ones" do
      start("a", "room")

      assert_equal("a", conversations.episodes("room").id)
    end
  end

  describe "#unreviewed" do
    it "has the closed episodes of before a restart and the ones closed since" do
      %w[a b].each { |id| start(id, "room #{id}") }
      opened.episodes("room a").close("quiet")
      conversations.episodes("room b").close("quiet")

      assert_equal(%w[a b], conversations.unreviewed.map(&:id))
    end

    it "has the one first whose room goes on as soon as it is reviewed" do
      %w[a b].each { |id| start(id, "room #{id}") }
      conversations.episodes("room a").close("quiet")
      conversations.episodes("room b").close("full")

      assert_equal(%w[b a], conversations.unreviewed.map(&:id))
    end
  end

  describe "#awaited" do
    before { start("a", "room") }

    it "is nothing while the episode is open" do
      assert_nil(conversations.awaited("room"))
    end

    it "is the full episode until it is reviewed" do
      conversations.episodes("room").close("full")
      awaited = conversations.awaited("room")
      conversations.mark_reviewed(awaited, "done", [])

      assert_equal(["a", nil], [awaited.id, conversations.awaited("room")])
    end
  end

  describe "#close_quiet" do
    it "closes only the episodes whose quiet hours are over" do
      start("a", "room a")
      later(3)
      start("b", "room b")
      later(1)
      conversations.close_quiet

      assert_equal(["a"], conversations.unreviewed.map(&:id))
    end
  end

  describe "#next_quiet_at" do
    it "is nothing without an open episode" do
      assert_nil(conversations.next_quiet_at)
    end

    it "is when the first episode gets quiet" do
      start("a", "room a")
      first = now.last
      later(3)
      start("b", "room b")

      assert_equal(first + (4 * 3600), conversations.next_quiet_at)
    end
  end

  describe "#live_workspaces" do
    it "has those of the conversations that go on" do
      %w[a b].each { |id| start(id, "room #{id}") }
      conversations.episodes("room a").close("quiet")

      assert_equal(["b"], conversations.live_workspaces)
    end
  end

  describe "#mark_reviewed" do
    before do
      start("a", "room")
      conversations.episodes("room").close("quiet")
      conversations.mark_reviewed(conversations.unreviewed.first, "done", ["Noted: A"])
    end

    it "saves the outcome" do
      review = Lyre::State::Review.new(outcome: "done", lines: ["Noted: A"], recorded_at: "2026-01-02T00:00:00.000Z")

      assert_equal(review, sessions.read("a").last)
    end

    it "tells its lines once in the same conversation, also after a restart" do
      told = %w[other room room].map do |id|
        lines = []
        opened.news(id).tell { |line| lines << line }
        lines
      end

      assert_equal([[], ["Noted: A"], []], told)
    end

    it "takes the episode off the list, also after a restart" do
      assert_equal([[], []], [conversations.unreviewed, opened.unreviewed])
    end
  end

  describe "the files of attachments" do
    def name_file(id, sha256)
      message = {role: "user", content: "[photo]", source: "owner", attachments: [{kind: "photo", sha256:}]}
      sessions.append(id, Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at: now.last.iso8601))
    end

    before do
      @names = %w[a b shared loose].to_h { |text| [text, media.keep(text, text)] }
      @names.each_key { |text| media.release(text) }
      %w[a b].each do |id|
        start(id, "room #{id}")
        [id, "shared"].each { |text| name_file(id, @names.fetch(text)) }
      end
    end

    def files = Dir.children(media_dir).map { |name| @names.key(name) }.sort

    it "are deleted at the start when no open episode names them" do
      opened

      assert_equal(%w[a b shared], files)
    end

    it "are deleted with their episode, unless another open one names them too" do
      conversations.episodes("room a").close("quiet")
      after_one = files
      conversations.episodes("room b").close("quiet")

      assert_equal([%w[b shared], []], [after_one, files])
    end

    it "are deleted when words of their episode were" do
      conversations.erased(["a"])

      assert_equal(%w[b shared], files)
    end

    it "are kept while a turn has them, and deleted after it when it saved none" do
      conversations.media.hold("room c", @names.fetch("a"))
      conversations.erased(["a"])
      held = files
      conversations.release_media("room c")

      assert_equal([%w[a b shared], %w[b shared]], [held, files])
    end
  end

  describe "#erased" do
    before do
      {"a" => "room a", "b" => "room b"}.each { |id, room| start(id, room) }
    end

    it "ends only the episodes that changed" do
      conversations.erased(["a"])

      assert_equal([false, true], ["room a", "room b"].map { |id| conversations.episodes(id).open? })
    end

    it "has the lines and the episodes to review as they are saved now" do
      conversations.episodes("room a").close("quiet")
      conversations.mark_reviewed(conversations.unreviewed.first, "done", ["Noted: A"])
      path = Dir.glob(File.join(dir, "**/a.jsonl")).first
      File.write(path, File.readlines(path).grep_v(/"type":"review"/).join)
      conversations.erased(["a"])
      lines = []
      conversations.news("room a").tell { |line| lines << line }

      assert_equal([[], ["a"]], [lines, conversations.unreviewed.map(&:id)])
    end

    it "has the offers as they are saved now" do
      offers = conversations.offers("room a")
      offers.add("a", "reminder", "Ann")
      path = Dir.glob(File.join(dir, "**/a.jsonl")).first
      File.write(path, File.read(path).sub("Ann", "[deleted]"))
      conversations.erased(["a"])

      assert_equal(["[deleted]"], offers.waiting.map(&:name))
    end
  end
end
