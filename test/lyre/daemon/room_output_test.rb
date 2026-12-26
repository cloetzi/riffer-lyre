# frozen_string_literal: true

require "test_helper"
require "support/fake_channel"
require "support/owner_prompt"
require "tmpdir"

describe Lyre::Daemon::RoomOutput do
  let(:dir) { Dir.mktmpdir }
  let(:channel) { FakeChannel.new }
  let(:journal) { Lyre::State::Journal.new(File.join(dir, "matrix.jsonl"), Lyre::State::WriteLock.new(dir)) }
  let(:outbox) {
    Lyre::Daemon::Outbox.new(channel, journal, room: "!home", log: -> (_line) { }, broken: -> (_problem) { })
  }
  let(:output) { Lyre::Daemon::RoomOutput.new(channel, journal, outbox, room: "!home", id: "$1") }

  before do
    journal.receive(
      Lyre::Channel::Message.new(
        channel: "matrix",
        room: "!home",
        sender: "@owner",
        text: "Hello?",
        id: "$1",
        sent_at: Time.at(0)
      )
    )
  end

  after do
    outbox.close
    FileUtils.remove_entry(dir)
  end

  def entry = journal.entries.first

  def sent
    outbox.close
    channel.rest
  end

  def ignore_failure
    yield
  rescue IOError
    nil
  end

  describe "#during_turn" do
    it "shows typing until the turn ends, however it ends" do
      seen = []
      ignore_failure do
        output.during_turn(OwnerPrompt.build("Hello?")) do
          seen = channel.events.dup
          raise IOError
        end
      end

      assert_equal([[:typing], %i[typing typed]], [seen, channel.events])
    end

    it "notes that the turn started, and with which prompt" do
      failed = OwnerPrompt.build("The failed question")
      output.during_turn(failed) { :completed }

      assert_equal(failed, entry.prompt)
    end
  end

  describe "#end_text" do
    it "sends nothing for a blank text" do
      ["", " \n"].each { |piece| output.text(piece) }
      output.end_text

      assert_empty(sent)
    end

    it "sends the pieces of each text as one message to the room, each with its own id" do
      ["It is", " noon. "].each { |piece| output.text(piece) }
      output.end_text
      output.text("Bye.")
      output.end_text

      assert_equal([[["!home", "It is noon."], ["!home", "Bye."]], ["$1-0", "$1-1"]], [sent, channel.ids])
    end

    it "notes a text before it is sent" do
      channel.refuse(1)
      output.text("It is noon.")
      output.end_text

      assert_equal([Lyre::State::Journal::Text.new(text: "It is noon.", last: false)], entry.texts)
    end
  end

  describe "#end_answer" do
    it "sends the text and notes that it is the last one" do
      output.text("It is noon.")
      output.end_answer

      assert_equal([[["!home", "It is noon."]], true], [sent, output.answered?])
    end
  end

  describe "#notice" do
    it "sends the line to the room" do
      output.notice("No tools.")

      assert_equal([[["!home", "No tools."]], false], [sent, output.answered?])
    end
  end

  describe "#last_notice" do
    it "sends the line to the room and notes that it is the last one" do
      output.last_notice("Stopped.")

      assert_equal([[["!home", "Stopped."]], true], [sent, output.answered?])
    end
  end

  describe "#send_again" do
    it "sends all texts of an answer that is not complete, with the same ids" do
      journal.write("$1", "Let me look.", last: false)
      output.send_again

      assert_equal([[["!home", "Let me look."]], ["$1-0"]], [sent, channel.ids])
    end
  end

  describe "#done" do
    it "forgets a message whose texts have arrived" do
      output.last_notice("Stopped.")
      output.done
      outbox.close

      assert_nil(entry)
    end

    it "notes that a message is answered whose texts have not arrived, also when none is the last one" do
      channel.refuse(100)
      output.notice("No tools.")
      output.done
      outbox.close

      assert(entry.answered)
    end
  end
end
