# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/session_header"
require "tmpdir"

describe Lyre::State::Sessions do
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { Lyre::State::Sessions.new(dir, writes) }
  let(:writes) { Lyre::State::WriteLock.new(dir, patience: 0) }
  let(:path) { File.join(dir, "a.jsonl") }

  let(:closing) { Lyre::State::Closing.new(reason: "quiet", recorded_at: "2026-01-02T03:04:05.000Z") }

  after { FileUtils.remove_entry(dir) }

  def said(content) = Riffer::Rig::Stores::MessageEntry.new(message: {role: "user", content:}, recorded_at: nil)

  def start(id, *rest, conversation: "room", previous: nil)
    recorded_at = "2026-01-02T03:04:05.000Z"
    episode = Lyre::State::Episode.new(id:, conversation:, previous:, fingerprint: nil, recorded_at:)
    sessions.start(id, [SessionHeader.build(id:), episode, *rest])
  end

  def save(*contents)
    sessions.append("a", SessionHeader.build)
    contents.each { |content| sessions.append("a", said(content)) }
  end

  def saved_messages = sessions.read("a").drop(1).map { |entry| entry.message.fetch(:content) }

  describe "#start" do
    it "saves nothing while another command holds the folder" do
      assert_raises(Errno::ETIMEDOUT) { writes.alone { sessions.start("a", [SessionHeader.build]) } }
    end

    it "saves the entries in their order, in a file that only its own user can read" do
      sessions.start("a", [SessionHeader.build, said("one"), said("two")])

      assert_equal([%w[one two], 0o600], [saved_messages, File.stat(path).mode & 0o777])
    end
  end

  describe "#append" do
    it "saves nothing while another command holds the folder" do
      assert_raises(Errno::ETIMEDOUT) { writes.alone { save } }
    end

    it "refuses text that is not UTF-8" do
      assert_raises_with_message(
        Lyre::State::Sessions::Unwritable,
        "session a: a message has text that is not valid UTF-8"
      ) { sessions.append("a", said("secret \xFF")) }
    end

    it "does not show the refused text in the full error" do
      shown = begin
        sessions.append("a", said("secret \xFF"))
      rescue Lyre::State::Sessions::Unwritable => e
        e.full_message
      end

      refute_includes(shown, "secret")
    end

    it "refuses a message for a session without a header" do
      assert_raises(Errno::ENOENT) { sessions.append("a", said("Hello")) }
    end

    it "creates a file that only its own user can read, whatever the umask" do
      before = File.umask(0)
      begin
        save
      ensure
        File.umask(before)
      end

      assert_equal(0o600, File.stat(path).mode & 0o777)
    end

    it "closes an existing file to other users" do
      save
      File.chmod(0o644, path)
      sessions.append("a", said("Hello"))

      assert_equal(0o600, File.stat(path).mode & 0o777)
    end

    it "loses only the entry that a crash cut off" do
      save("one", "två")
      File.truncate(path, File.binread(path).index("\xA5".b))
      sessions.append("a", said("three"))

      assert_equal(%w[one three], saved_messages)
    end
  end

  describe "#read" do
    it "returns nothing for an unknown session" do
      assert_empty(sessions.read("a"))
    end

    it "returns the entries in the order they were added" do
      save("one\ntwo", "tre är")

      assert_equal(["one\ntwo", "tre är"], saved_messages)
    end
  end

  describe "#list" do
    it "leaves out a session whose header a crash cut off" do
      File.write(path, "{\"type\":\"header\",\"id\"")

      assert_empty(sessions.list)
    end

    it "leaves out a session that a crash cut off while it was started" do
      File.write("#{path}.new", "{\"type\":\"header\"")

      assert_empty(sessions.list)
    end

    it "finds a header that was saved again after a crash cut it off" do
      File.write(path, "{\"type\":\"header\",\"id\"")
      save

      assert_equal(["a"], sessions.list.map(&:id))
    end

    it "says when a session last changed" do
      save
      changed = Time.utc(2026, 1, 2)
      File.utime(changed, changed, path)

      assert_equal([changed], sessions.list.map(&:updated))
    end

    it "returns the sessions of one folder when asked for it" do
      save
      sessions.append("b", SessionHeader.build(id: "b", cwd: "/other"))

      assert_equal(["b"], sessions.list(cwd: "/other").map(&:id))
    end
  end

  describe "#newest_first" do
    it "gives the entries of the other sessions, the newest first" do
      %w[a b c].each { |id| sessions.append(id, SessionHeader.build(id:)) }

      assert_equal([["c"], ["a"]], sessions.newest_first(except: "b").map { |entries| entries.map(&:id) }.to_a)
    end
  end

  describe "#latest_episode" do
    it "leaves out a session that a crash cut off before it named its conversation" do
      start("a")
      sessions.append("b", SessionHeader.build(id: "b"))

      assert_equal("a", sessions.latest_episode("room").id)
    end

    it "leaves out the episodes of other conversations" do
      start("a", conversation: "!other/room:example.org")

      assert_nil(sessions.latest_episode("room"))
    end

    it "is the episode that no other one follows, whatever the file names" do
      start("c")
      start("a", previous: "c")
      start("b", previous: "a")
      start("d", conversation: "other")

      assert_equal("b", sessions.latest_episode("room").id)
    end
  end

  describe "#conversations" do
    it "names each conversation once" do
      start("a")
      start("b", previous: "a")
      start("c", conversation: "other")
      sessions.append("d", SessionHeader.build(id: "d"))

      assert_equal(%w[room other], sessions.conversations)
    end
  end

  describe "#unreviewed_episodes" do
    it "leaves out an open episode and a session without one" do
      start("a")
      save

      assert_empty(sessions.unreviewed_episodes)
    end

    it "leaves out a closed one with a review" do
      start(
        "a",
        closing,
        Lyre::State::Review.new(outcome: "failed", lines: [], recorded_at: "2026-01-02T03:04:05.000Z")
      )

      assert_empty(sessions.unreviewed_episodes)
    end

    it "finds the closed ones of all conversations, and older ones that another one follows" do
      start("a")
      start("b", previous: "a")
      start("c", said("one"), closing, conversation: "other")

      assert_equal(%w[a c], sessions.unreviewed_episodes.map(&:id))
    end
  end

  describe "#untold_reviews" do
    def review(*lines)
      Lyre::State::Review.new(outcome: "done", lines:, recorded_at: "2026-01-02T03:04:05.000Z")
    end

    it "leaves out other conversations, and reviews without lines or whose lines were told" do
      start("a", closing, review("Noted: A"), conversation: "other")
      start("b", closing, review)
      start("c", closing, review("Noted: C"), review)
      start("d", closing)

      assert_empty(sessions.untold_reviews("room"))
    end

    it "has the reviews with lines by their episode" do
      start("a", closing, review("Noted: A"))

      assert_equal({"a" => ["Noted: A"]}, sessions.untold_reviews("room").to_h { |key, value| [key.id, value.lines] })
    end
  end

  describe "#offers" do
    def offer(name) = Lyre::State::Offer.new(episode: "a", kind: "skill", name:, status: "made", recorded_at: "2026")

    it "has the offers of the conversation in their order" do
      start("a", closing, offer("plan"), offer("tea"))
      start("b", closing, offer("other"), conversation: "other")

      assert_equal(%w[plan tea], sessions.offers("room").map(&:name))
    end
  end

  describe "#delete" do
    it "keeps the session while another command holds the folder" do
      save

      assert_raises(Errno::ETIMEDOUT) { writes.alone { sessions.delete("a") } }
    end

    it "removes the session" do
      save
      sessions.delete("a")

      assert_empty(sessions.list)
    end

    it "ignores an unknown session" do
      assert_nil(sessions.delete("a"))
    end
  end
end
