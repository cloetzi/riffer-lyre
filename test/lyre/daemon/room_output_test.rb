# frozen_string_literal: true

require "test_helper"
require "support/fake_channel"

describe Lyre::Daemon::RoomOutput do
  let(:channel) { FakeChannel.new }
  let(:output) { Lyre::Daemon::RoomOutput.new(channel, "!home") }

  def write(*pieces)
    pieces.each { |piece| output.text(piece) }
    output.end_text
  end

  describe "#during_turn" do
    it "shows typing until the turn ends, however it ends" do
      seen = []
      begin
        output.during_turn do
          seen = channel.events.dup
          raise IOError
        end

      rescue IOError
        nil
      end

      assert_equal([[:typing], %i[typing typed]], [seen, channel.events])
    end
  end

  describe "#end_text" do
    it "sends nothing for a blank text" do
      write("", " \n")

      assert_empty(channel.rest)
    end

    it "sends the pieces of each text as one message to the room" do
      write("It is", " noon. ")
      write("Bye.")

      assert_equal([["!home", "It is noon."], ["!home", "Bye."]], channel.rest)
    end

    it "does not send a text again after sending it failed" do
      failing = FakeChannel.new
      attempts = []
      failing.define_singleton_method(:send_text) do |_room, text|
        attempts << text
        raise IOError, "gone" if attempts.one?
      end

      output = Lyre::Daemon::RoomOutput.new(failing, "!home")
      %w[One. Two.].each do |text|
        output.text(text)
        output.end_text
      rescue IOError
        nil
      end

      assert_equal(%w[One. Two.], attempts)
    end
  end

  describe "#notice" do
    it "sends the line to the room" do
      output.notice("Stopped.")

      assert_equal([["!home", "Stopped."]], channel.rest)
    end
  end
end
