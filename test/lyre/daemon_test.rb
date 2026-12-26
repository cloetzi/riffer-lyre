# frozen_string_literal: true

require "test_helper"
require "support/fake_channel"

describe Lyre::Daemon do
  let(:stopping) { Queue.new }

  def router(events)
    Object.new.tap { |router| router.define_singleton_method(:close) { events << :router_closed } }
  end

  describe ".run" do
    it "closes everything when a channel can't connect" do
      channel = FakeChannel.new(problem: "matrix: no answer")

      begin
        Lyre::Daemon.run([channel], router(channel.events), stopping:)
      rescue Lyre::Invalid => e
        channel.events << e.message
      end

      assert_equal([:start, :stop, :router_closed, :close, "matrix: no answer"], channel.events)
    end

    it "passes on each message that a channel receives" do
      channel = FakeChannel.new
      received = []
      routes = router(channel.events)
      routes.define_singleton_method(:receive) { |message| received << message.text }
      running = Thread.new { Lyre::Daemon.run([channel], routes, stopping:) }
      channel.wait_until_started
      channel.say("Hello")
      stopping << nil
      running.join

      assert_equal(["Hello"], received)
    end

    it "returns the problem of a channel that breaks down" do
      channel = FakeChannel.new
      running = Thread.new { Lyre::Daemon.run([channel], router(channel.events), stopping:) }
      channel.wait_until_started
      channel.break_down("matrix: gone")

      assert_equal("matrix: gone", running.value)
    end

    it "closes a channel only after the router, because running turns still send their answers" do
      channel = FakeChannel.new
      stopping << nil
      Lyre::Daemon.run([channel], router(channel.events), stopping:)

      assert_equal(%i[start stop router_closed close], channel.events)
    end
  end
end
