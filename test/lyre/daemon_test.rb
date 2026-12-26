# frozen_string_literal: true

require "test_helper"

describe Lyre::Daemon do
  let(:events) { Queue.new }
  let(:stopping) { Queue.new }

  def router(name, problem: nil)
    router = Object.new
    recorded = events
    router.define_singleton_method(:start) do |broken:|
      recorded << [name, :start]
      raise Lyre::Invalid, [problem] if problem

      @broken = broken
    end

    router.define_singleton_method(:break_down) { |line| @broken.call(line) }
    %i[stop close].each { |step| router.define_singleton_method(step) { recorded << [name, step] } }
    router
  end

  def recorded = Array.new(events.size) { events.pop }

  describe ".run" do
    it "closes everything when a channel can't connect" do
      begin
        Lyre::Daemon.run([router(:matrix, problem: "matrix: no answer")], stopping:)
      rescue Lyre::Invalid => e
        events << e.message
      end

      assert_equal([%i[matrix start], %i[matrix stop], %i[matrix close], "matrix: no answer"], recorded)
    end

    it "returns the problem of a channel that breaks down" do
      matrix = router(:matrix)
      running = Thread.new { Lyre::Daemon.run([matrix], stopping:) }
      events.pop(timeout: 10)
      sleep(0.01) until running.stop?
      matrix.break_down("matrix: gone")

      assert_equal("matrix: gone", running.value)
    end

    it "stops all channels before it closes one" do
      stopping << nil
      Lyre::Daemon.run([router(:matrix), router(:signal)], stopping:)

      assert_equal(%i[start start stop stop close close], recorded.map(&:last))
    end
  end
end
