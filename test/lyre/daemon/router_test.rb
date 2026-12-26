# frozen_string_literal: true

require "test_helper"

describe Lyre::Daemon::Router do
  let(:log) { [] }
  let(:started) { [] }

  def incoming(text, channel: "matrix", room: "!home", sender: "@owner")
    Lyre::Channel::Message.new(channel:, room:, sender:, text:, id: "$1", sent_at: Time.at(0))
  end

  def router(&)
    allowed = {"matrix" => ["@owner"], "signal" => []}
    Lyre::Daemon::Router.new(allowed, log: -> (line) { log << line }) do |channel, room|
      posts = []
      started << [channel, room, posts]
      actor = Object.new
      actor.define_singleton_method(:post) { |text| posts << text }
      actor.define_singleton_method(:close) { yield(room) }
      actor
    end
  end

  describe "#receive" do
    it "drops a message from someone who is not allowed and logs neither sender nor text" do
      router.receive(incoming("Hello", sender: "@Owner"))

      assert_equal([[], ["channel matrix: ignored a message from someone who is not allowed"]], [started, log])
    end

    it "allows nobody on a channel whose list is empty" do
      router.receive(incoming("Hello", channel: "signal"))

      assert_empty(started)
    end

    it "passes the messages of a room to one actor and starts another for another room" do
      messages = [incoming("One"), incoming("Two"), incoming("Three", room: "!work")]
      routes = router
      messages.each { |message| routes.receive(message) }

      assert_equal([["matrix", "!home", %w[One Two]], ["matrix", "!work", ["Three"]]], started)
    end
  end

  describe "#close" do
    it "closes all actors at the same time, because each may wait for its turn" do
      closing = Queue.new
      met = Queue.new
      routes = router do |room|
        closing << room
        met << (closing.size == 2 || !met.pop(timeout: 10).nil?)
      end

      %w[!home !work].each { |room| routes.receive(incoming("Hello", room:)) }
      routes.close

      assert_equal(2, closing.size)
    end
  end
end
