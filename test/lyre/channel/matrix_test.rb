# frozen_string_literal: true

require "test_helper"
require "support/fake_sidecar"
require "support/matrix_settings"

describe Lyre::Channel::Matrix do
  let(:sidecar) { FakeSidecar.new({"event" => "ready"}) }
  let(:log) { [] }
  let(:broken) { Queue.new }
  let(:moved) { Queue.new }
  let(:received) { Queue.new }
  let(:channel) { Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) { sidecar } }

  after { channel.close }

  def start(position: nil)
    channel.start(position:, broken: broken.method(:<<).to_proc, moved: moved.method(:<<).to_proc) do |message|
      received << message
    end
  end

  def answer_sends(problem = nil, room_gone: false)
    sidecar.on_write do |command|
      next unless command["command"] == "send"

      answer = problem ? {
        "event" => "not_sent",
        "problem" => problem,
        "room_gone" => room_gone
      } : {"event" => "sent", "id" => "$sent"}
      sidecar.report({**answer, "request" => command.fetch("request")})
    end
  end

  def incoming(text)
    {
      "event" => "message",
      "room" => "!home",
      "sender" => "@owner:example.org",
      "id" => "$1",
      "sent_at_ms" => 1500,
      "text" => text,
      "reply_to" => nil
    }
  end

  describe ".open" do
    it "starts nothing before the channel starts" do
      opened = Lyre::Channel::Matrix.open(MatrixSettings.channel, folder: "/nowhere", env: {}, log: log.method(:<<))

      assert_raises_with_message(
        Lyre::Invalid,
        "channel \"matrix\" is missing environment variables: LYRE_MATRIX_KEY"
      ) { opened.start(position: nil, broken: broken.method(:<<), moved: moved.method(:<<)) { nil } }
    end
  end

  describe "#start" do
    it "raises what the program says when it can't connect" do
      failing = FakeSidecar.new({"event" => "failed", "problem" => "no answer"}).tap(&:finish)
      channel = Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) { failing }

      assert_raises_with_message(Lyre::Invalid, "channel matrix: no answer") do
        channel.start(position: nil, broken: broken.method(:<<), moved: moved.method(:<<)) { nil }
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
          sent_at: Time.at(1.5),
          reply_to: nil,
          attachments: []
        ),
        received.pop(timeout: 5)
      )
    end

    it "passes on the position that was reached" do
      start
      sidecar.report({"event" => "position", "position" => "s1"})

      assert_equal("s1", moved.pop(timeout: 5))
    end

    it "starts the program at the given position" do
      positions = []
      channel = Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) do |position|
        positions << position
        sidecar
      end

      channel.start(position: "s1", broken: broken.method(:<<), moved: moved.method(:<<)) { nil }
      channel.close

      assert_equal(["s1"], positions)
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

    it "reports a line of the program that it can't read" do
      start
      sidecar.report({"event" => "unknown"})

      assert_equal("channel matrix: reading from the Matrix program failed: KeyError", broken.pop(timeout: 5))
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
        Lyre::Channel::NotSent,
        "channel matrix: the Matrix program ended by itself"
      ) { channel.send_text("!home", "Hello", id: "$1-0") }
    end

    it "raises when the program ends before it has answered" do
      start
      sidecar.on_write { sidecar.finish }

      assert_raises(Lyre::Channel::NotSent) { channel.send_text("!home", "Hello", id: "$1-0") }
    end

    it "raises when a message that can't be noted ends the reading before it has answered" do
      full = -> (_message) { raise Errno::ENOSPC }
      channel.start(position: nil, broken: broken.method(:<<), moved: moved.method(:<<), &full)
      sidecar.on_write { sidecar.report(incoming("Hello")) }

      assert_raises_with_message(
        Lyre::Channel::NotSent,
        "channel matrix: reading from the Matrix program failed: Errno::ENOSPC"
      ) { channel.send_text("!home", "Hello", id: "$1-0") }
    end

    it "raises why the text was not sent" do
      start
      answer_sends("no such room")

      assert_raises_with_message(Lyre::Channel::NotSent, "no such room") {
        channel.send_text("!home", "Hello", id: "$1-0")
      }
    end

    it "says when the text can never arrive" do
      start
      answer_sends("Lyre is not in the room", room_gone: true)

      assert_raises_with_message(Lyre::Channel::RoomGone, "Lyre is not in the room") {
        channel.send_text("!home", "Hello", id: "$1-0")
      }
    end

    it "sends a long text in parts, one after the other" do
      start
      answer_sends
      text = "#{"a" * 5000}\n#{"b" * 5000}"
      shown = channel.send_text("!home", text, id: "$1-0")
      sent = Array.new(sidecar.written.size) { sidecar.written.pop }

      assert_equal(
        [
          [[1, "!home", "#{"a" * 5000}\n", "$1-0-0"], [2, "!home", "b" * 5000, "$1-0-1"]],
          text.lines.map { |part| Lyre::Channel::Shown.new(id: "$sent", text: part) }
        ],
        [sent.map { |command| command.values_at("request", "room", "text", "transaction") }, shown]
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
    it "keeps later messages and positions out, so that they come again, but still sends" do
      start
      channel.stop
      sidecar.report(incoming("Too late"))
      sidecar.report({"event" => "position", "position" => "s1"})
      answer_sends
      channel.send_text("!home", "Bye", id: "$1-0")

      assert_equal([0, 0], [received.size, moved.size])
    end
  end

  describe "#close" do
    it "does nothing when the program did not start" do
      channel = Lyre::Channel::Matrix.new("matrix", log: log.method(:<<)) { raise Lyre::Invalid, ["no key"] }
      begin
        channel.start(position: nil, broken: broken.method(:<<), moved: moved.method(:<<)) { nil }
      rescue Lyre::Invalid
        nil
      end

      channel.show_typing("!home", false)

      assert_nil(channel.close)
    end
  end
end
