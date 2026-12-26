# frozen_string_literal: true

require "test_helper"
require "support/fake_sidecar"
require "support/matrix_settings"

describe Lyre::Channel::Matrix do
  let(:sidecar) { FakeSidecar.new({"event" => "ready"}) }
  let(:log) { [] }
  let(:broken) { Queue.new }
  let(:received) { Queue.new }
  let(:channel) { Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) { sidecar } }

  after { channel.close }

  def start = channel.start(broken: -> (problem) { broken << problem }) { |message| received << message }

  def answer_sends(problem = nil)
    sidecar.on_write do |command|
      next unless command["command"] == "send"

      event = problem ? "not_sent" : "sent"
      sidecar.report({"event" => event, "request" => command.fetch("request"), "problem" => problem}.compact)
    end
  end

  def incoming(text)
    {
      "event" => "message",
      "room" => "!home",
      "sender" => "@owner:example.org",
      "id" => "$1",
      "sent_at_ms" => 1500,
      "text" => text
    }
  end

  describe ".open" do
    it "starts nothing before the channel starts" do
      opened = Lyre::Channel::Matrix.open(MatrixSettings.channel, folder: "/nowhere", env: {}, log: log.method(:<<))

      assert_raises_with_message(
        Lyre::Invalid,
        "channel \"matrix\" is missing environment variables: LYRE_MATRIX_KEY"
      ) { opened.start(broken: broken.method(:<<)) { nil } }
    end
  end

  describe "#start" do
    it "raises what the program says when it can't connect" do
      failing = FakeSidecar.new({"event" => "failed", "problem" => "no answer"}).tap(&:finish)
      channel = Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) { failing }

      assert_raises_with_message(Lyre::Invalid, "channel matrix: no answer") do
        channel.start(broken: broken.method(:<<)) { nil }
      end
    end

    it "passes on a message" do
      start
      sidecar.report(incoming("Hello"))

      assert_equal(
        Lyre::Channel::Message.new(
          channel: "matrix",
          room: "!home",
          sender: "@owner:example.org",
          text: "Hello",
          id: "$1",
          sent_at: Time.at(1.5)
        ),
        received.pop(timeout: 5)
      )
    end

    it "logs a note" do
      start
      sidecar.report({"event" => "note", "text" => "left a room"})
      channel.close

      assert_equal(["channel matrix: left a room"], log)
    end

    it "reports a program that ends by itself" do
      start
      sidecar.finish

      assert_equal("channel matrix: the Matrix program ended by itself", broken.pop(timeout: 5))
    end

    it "does not report a program that ends because it was closed" do
      start
      channel.close

      assert_empty(broken)
    end
  end

  describe "#send_text" do
    it "raises when the program is gone" do
      start
      sidecar.finish
      broken.pop(timeout: 5)

      assert_raises_with_message(
        Lyre::Channel::Matrix::NotSent,
        "channel matrix: the Matrix program ended by itself"
      ) { channel.send_text("!home", "Hello") }
    end

    it "raises when the program ends before it has answered" do
      start
      sidecar.on_write { sidecar.finish }

      assert_raises(Lyre::Channel::Matrix::NotSent) { channel.send_text("!home", "Hello") }
    end

    it "raises why the text was not sent" do
      start
      answer_sends("no such room")

      assert_raises_with_message(Lyre::Channel::Matrix::NotSent, "no such room") {
        channel.send_text("!home", "Hello")
      }
    end

    it "sends a long text in parts, one after the other" do
      start
      answer_sends
      text = "#{"a" * 5000}\n#{"b" * 5000}"
      channel.send_text("!home", text)
      sent = Array.new(sidecar.written.size) { sidecar.written.pop }

      assert_equal(
        [[1, "!home", "#{"a" * 5000}\n"], [2, "!home", "b" * 5000]],
        sent.map { |command| command.values_at("request", "room", "text") }
      )
    end
  end

  describe "#show_typing" do
    it "tells the program" do
      start
      channel.show_typing("!home", true)

      assert_equal({"command" => "typing", "room" => "!home", "active" => true}, sidecar.written.pop(timeout: 5))
    end
  end

  describe "#stop" do
    it "tells the program, so that later messages stay on the homeserver" do
      start
      channel.stop

      assert_equal({"command" => "stop"}, sidecar.written.pop(timeout: 5))
    end

    it "keeps later messages out, but still sends" do
      start
      channel.stop
      sidecar.report(incoming("Too late"))
      answer_sends
      channel.send_text("!home", "Bye")

      assert_empty(received)
    end
  end

  describe "#close" do
    it "does nothing when the program did not start" do
      channel = Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) { raise Lyre::Invalid, ["no key"] }
      begin
        channel.start(broken: broken.method(:<<)) { nil }
      rescue Lyre::Invalid
        nil
      end

      channel.show_typing("!home", false)

      assert_nil(channel.close)
    end
  end
end
