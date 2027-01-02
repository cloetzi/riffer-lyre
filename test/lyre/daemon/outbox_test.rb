# frozen_string_literal: true

require "test_helper"
require "support/fake_channel"
require "tmpdir"

describe Lyre::Daemon::Outbox do
  let(:dir) { Dir.mktmpdir }
  let(:channel) { FakeChannel.new }
  let(:journal) { Lyre::State::Journal.new(File.join(dir, "matrix.jsonl"), Lyre::State::WriteLock.new(dir)) }
  let(:log) { [] }
  let(:broken) { Queue.new }
  let(:outbox) { open_outbox }

  before { %w[$1 $2].each { |id| receive(id) } }

  after do
    outbox.close
    FileUtils.remove_entry(dir)
  end

  def open_outbox(channel: self.channel(), room: "!home", first_pause: 0.01)
    Lyre::Daemon::Outbox.new(
      channel,
      journal,
      room:,
      log: log.method(:<<),
      broken: broken.method(:<<).to_proc,
      first_pause:
    )
  end

  def receive(id)
    journal.receive(
      Lyre::Channel::Message.new(
        channel: "matrix",
        room: "!home",
        sender: "@owner",
        text: "Hello?",
        id:,
        sent_at: Time.at(0),
        reply_to: nil,
        attachments: []
      )
    )
  end

  def open_messages = journal.entries.map { |entry| entry.cause.id }

  describe ".new" do
    it "sends the texts of its room that have not arrived before a restart, with the same ids and before newer ones" do
      unreachable = FakeChannel.new.tap { |channel| channel.refuse(100) }
      before = open_outbox(channel: unreachable, first_pause: 60)
      before.send_text("$1", "One", last: false)
      open_outbox(channel: unreachable, room: "!work").tap { |other| other.send_text("$2", "Two", last: false) }.close
      before.close
      waiting = journal.texts.map(&:id)
      outbox.send_text("$2", "Three", last: false)

      assert_equal([[%w[!home One], %w[!home Three]], waiting.first], [channel.take(2), channel.ids.first])
    end
  end

  describe "#send_text" do
    it "sends the texts in their order, each with its own id" do
      outbox.send_text("$1", "One", last: false)
      outbox.send_text("$1", "Two", last: false)

      assert_equal([[%w[!home One], %w[!home Two]], 2], [channel.take(2), channel.ids.uniq.size])
    end

    it "sends a text again until it arrives, before a newer one, and logs that once" do
      channel.refuse(3)
      outbox.send_text("$1", "Old", last: false)
      outbox.send_text("$2", "New", last: false)

      assert_equal(
        [[%w[!home Old], %w[!home New]], ["a text was not sent; trying again until it is"]],
        [channel.take(2), log]
      )
    end

    it "tells that a text has arrived only once the channel took it" do
      refusals = [false, true, true]
      arrived = []
      seen = []
      channel.define_singleton_method(:send_text) do |*, **|
        seen << arrived.dup
        raise Lyre::Channel::NotSent if refusals.pop

        []
      end

      outbox.send_text("$1", "One", last: false) { arrived << true }
      sleep(0.01) until refusals.empty?
      outbox.close

      assert_equal([[[], [], []], [true]], [seen.first(3), arrived])
    end

    it "never tells that a text has arrived whose room is gone" do
      arrived = []
      channel.define_singleton_method(:send_text) { |*, **| raise Lyre::Channel::RoomGone, "gone" }
      outbox.send_text("$1", "One", last: false) { arrived << true }
      outbox.close

      assert_empty(arrived)
    end

    it "drops a text for a room that is gone, and logs that" do
      gone = "Lyre is not in the room"
      channel.define_singleton_method(:send_text) { |*, **| raise Lyre::Channel::RoomGone, gone }
      outbox.send_text("$1", "One", last: true)
      outbox.finish("$1")
      outbox.close

      assert_equal(
        [[], ["$2"], ["a text was dropped, because it can never arrive: Lyre is not in the room"]],
        [journal.texts, open_messages, log]
      )
    end

    it "forgets a text once it has arrived" do
      outbox.send_text("$1", "One", last: false)
      outbox.close

      assert_empty(journal.texts)
    end

    it "holds up no other room" do
      unreachable = FakeChannel.new.tap { |channel| channel.refuse(100) }
      stuck = open_outbox(channel: unreachable, room: "!work")
      stuck.send_text("$1", "One", last: false)
      outbox.send_text("$2", "Two", last: false)

      assert_equal([%w[!home Two]], channel.take(1))
    ensure
      stuck.close
    end
  end

  describe "#send_file" do
    def send_file(outbox = self.outbox()) = outbox.send_file("$1", "a,b", filename: "a.csv", caption: "Here")

    def unsent = Dir.children(File.join(dir, "matrix.files"))

    it "sends it in its place among the texts, and keeps it only until then" do
      channel.refuse(2)
      outbox.send_text("$1", "One", last: false)
      send_file
      kept = unsent.size
      outbox.send_text("$1", "Two", last: true)
      sent = channel.take(3)
      outbox.close

      assert_equal([1, [%w[!home One], ["!home", "a.csv", "a,b", "Here"], %w[!home Two]], []], [kept, sent, unsent])
    end

    it "sends it after a restart, with the same id" do
      unreachable = FakeChannel.new.tap { |channel| channel.refuse(100) }
      open_outbox(channel: unreachable, first_pause: 60).tap { |before| send_file(before) }.close
      waiting = journal.texts.map(&:id)
      outbox

      assert_equal([[["!home", "a.csv", "a,b", "Here"]], waiting], [channel.take(1), channel.ids])
    end

    it "sends nothing in the place of a file that was deleted, and goes on" do
      unreachable = FakeChannel.new.tap { |channel| channel.refuse(100) }
      open_outbox(channel: unreachable, first_pause: 60).tap { |before| send_file(before) }.close
      FileUtils.rm(Dir[File.join(dir, "matrix.files/*")])
      outbox.send_text("$1", "Two", last: true)

      assert_equal(
        [[%w[!home Two]], ["a file was dropped, because the owner had something deleted before it arrived"]],
        [channel.take(1), log.last(1)]
      )
    end

    it "says so when the chat app never takes a file of this size" do
      channel.define_singleton_method(:send_file) { |*, **| raise Lyre::Channel::AttachmentTooLarge }
      send_file

      assert_equal([["!home", format(Lyre::Daemon::Outbox::TOO_LARGE, "a.csv")]], channel.take(1))
    end

    it "drops it when its room is gone" do
      channel.define_singleton_method(:send_file) { |*, **| raise Lyre::Channel::RoomGone, "gone" }
      send_file
      outbox.close

      assert_equal([[], []], [unsent, journal.texts])
    end
  end

  describe "#finish" do
    it "keeps a message until its texts have arrived" do
      channel.refuse(1)
      seen = []
      journal = self.journal()
      channel.define_singleton_method(:send_text) do |room, text, id:|
        seen << journal.entries.size
        super(room, text, id:)
      end

      outbox.send_text("$1", "One", last: false)
      outbox.finish("$1")
      channel.take(1)
      outbox.close

      assert_equal([[2, 2], ["$2"]], [seen, open_messages])
    end

    it "tells when the message can't be noted as done" do
      journal.define_singleton_method(:finish) { |_id| raise Errno::ENOSPC }
      outbox.finish("$1")

      assert_equal("sending to a room: ended by Errno::ENOSPC", broken.pop(timeout: FakeChannel::WAIT_SECONDS))
    end
  end

  describe "#close" do
    it "sends what is still waiting" do
      outbox.send_text("$1", "One", last: false)
      outbox.finish("$1")
      outbox.close

      assert_equal([[%w[!home One]], ["$2"]], [channel.rest, open_messages])
    end

    it "keeps a message whose text can't be sent, without waiting for the next try" do
      channel.refuse(100)
      waiting = open_outbox(first_pause: 60)
      waiting.send_text("$1", "One", last: false)
      waiting.finish("$1")
      sleep(0.01) until log.any?
      waiting.close

      assert_equal(["$1", "$2"], open_messages)
    end

    it "gives up on a text that takes too long" do
      begun = Queue.new
      channel.define_singleton_method(:send_text) do |*, **|
        begun << true
        sleep
      end

      outbox.send_text("$1", "One", last: false)
      outbox.finish("$1")
      begun.pop(timeout: FakeChannel::WAIT_SECONDS)
      outbox.close(seconds: 0.01)

      assert_equal(["$1", "$2"], open_messages)
    end
  end
end
