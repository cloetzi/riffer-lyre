# frozen_string_literal: true

require "test_helper"
require "support/fake_channel"
require "tmpdir"

describe Lyre::Daemon::RoomOutput do
  let(:dir) { Dir.mktmpdir }
  let(:channel) { FakeChannel.new }
  let(:journal) { Lyre::State::Journal.new(File.join(dir, "matrix.jsonl")) }
  let(:output) { Lyre::Daemon::RoomOutput.new(channel, journal, room: "!home", id: "$1") }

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

  after { FileUtils.remove_entry(dir) }

  def entry = journal.entries.first

  def fail_to_send
    channel.define_singleton_method(:send_text) { |_room, _text, id:| raise IOError, id }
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
        output.during_turn("Hello?") do
          seen = channel.events.dup
          raise IOError
        end
      end

      assert_equal([[:typing], %i[typing typed]], [seen, channel.events])
    end

    it "notes that the turn started, and with which prompt" do
      output.during_turn("The failed question") { :completed }

      assert_equal("The failed question", entry.prompt)
    end
  end

  describe "#end_text" do
    it "sends nothing for a blank text" do
      ["", " \n"].each { |piece| output.text(piece) }
      output.end_text

      assert_empty(channel.rest)
    end

    it "sends the pieces of each text as one message to the room, each with its own id" do
      ["It is", " noon. "].each { |piece| output.text(piece) }
      output.end_text
      output.text("Bye.")
      output.end_text

      assert_equal([[["!home", "It is noon."], ["!home", "Bye."]], ["$1-0", "$1-1"]], [channel.rest, channel.ids])
    end

    it "notes a text before it is sent" do
      fail_to_send
      output.text("It is noon.")
      ignore_failure { output.end_text }

      assert_equal([Lyre::State::Journal::Text.new(text: "It is noon.", last: false)], entry.texts)
    end
  end

  describe "#end_answer" do
    it "sends the text and notes that it is the last one" do
      output.text("It is noon.")
      output.end_answer

      assert_equal([[["!home", "It is noon."]], true], [channel.rest, output.answered?])
    end
  end

  describe "#notice" do
    it "sends the line to the room" do
      output.notice("No tools.")

      assert_equal([[["!home", "No tools."]], false], [channel.rest, output.answered?])
    end
  end

  describe "#last_notice" do
    it "sends the line to the room and notes that it is the last one" do
      output.last_notice("Stopped.")

      assert_equal([[["!home", "Stopped."]], true], [channel.rest, output.answered?])
    end
  end

  describe "#send_again" do
    it "sends all texts of an answer that is not complete, with the same ids" do
      journal.write("$1", "Let me look.", last: false)
      output.send_again

      assert_equal([[["!home", "Let me look."]], ["$1-0"]], [channel.rest, channel.ids])
    end

    it "leaves out what follows the last text, which says that sending it failed" do
      journal.write("$1", "It is noon.", last: true)
      journal.write("$1", "The answer failed", last: true)
      output.send_again

      assert_equal([["!home", "It is noon."]], channel.rest)
    end
  end

  describe "#done" do
    it "keeps a message whose last text was not sent, so that a restart sends it" do
      fail_to_send
      ignore_failure { output.last_notice("Stopped.") }
      output.done

      refute_nil(entry)
    end

    it "forgets a message that is answered" do
      output.last_notice("Stopped.")
      output.done

      assert_nil(entry)
    end
  end
end
