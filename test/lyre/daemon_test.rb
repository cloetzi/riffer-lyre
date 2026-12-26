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

  def worker(name)
    worker = Object.new
    recorded = events
    worker.define_singleton_method(:start) { |**| recorded << [name, :start] }
    worker.define_singleton_method(:close) { recorded << [name, :close] }
    worker
  end

  def run_daemon(*routers) = Lyre::Daemon.run(routers, worker(:background), worker(:jobs), stopping:)

  def recorded = Array.new(events.size) { events.pop }

  describe ".run" do
    it "closes everything when a channel can't connect" do
      begin
        run_daemon(router(:matrix, problem: "matrix: no answer"))
      rescue Lyre::Invalid => e
        events << e.message
      end

      assert_equal(
        [
          %i[matrix start],
          %i[matrix stop],
          %i[jobs close],
          %i[background close],
          %i[matrix close],
          "matrix: no answer"
        ],
        recorded
      )
    end

    it "returns the problem of a channel that breaks down" do
      matrix = router(:matrix)
      running = Thread.new { run_daemon(matrix) }
      events.pop(timeout: 10)
      sleep(0.01) until running.stop?
      matrix.break_down("matrix: gone")

      assert_equal("matrix: gone", running.value)
    end

    it "stops all channels, then the jobs and the background work, and only then closes the channels" do
      stopping << nil
      run_daemon(router(:matrix), router(:signal))

      steps = %i[matrix signal].product([:start]) +
        [%i[background start], %i[jobs start]] +
        %i[matrix signal].product([:stop]) +
        [%i[jobs close], %i[background close]] +
        %i[matrix signal].product([:close])

      assert_equal(steps, recorded)
    end
  end
end
