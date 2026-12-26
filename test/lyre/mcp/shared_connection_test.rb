# frozen_string_literal: true

require "test_helper"
require "faraday"

describe Lyre::Mcp::SharedConnection do
  let(:closed) { Queue.new }
  let(:shared) do
    closings = closed
    share { closings << true }
  end

  def share(close_seconds: 5, &on_close)
    connection = Object.new
    connection.define_singleton_method(:close, &on_close)
    connection.define_singleton_method(:call_tool) { |name, arguments, &stop| [name, arguments, stop.call] }
    connection.define_singleton_method(:reconnect) { :fresh }
    Lyre::Mcp::SharedConnection.new(connection, close_seconds:)
  end

  def wait_for_close = closed.pop(timeout: 5)

  describe "#acquire" do
    it "refuses once the connection is retired" do
      before = shared.acquire
      shared.retire

      assert_equal([true, false], [before, shared.acquire])
    end
  end

  describe "#release" do
    it "keeps a connection that is not retired open" do
      shared.acquire
      shared.release

      refute_predicate(shared, :closed?)
    end

    it "closes a retired connection only after its last call" do
      2.times { shared.acquire }
      shared.retire
      shared.release
      sleep(0.05)
      before = closed.length
      shared.release

      assert_equal([0, true], [before, wait_for_close])
    end
  end

  describe "#retire" do
    it "says whether this call retired it" do
      assert_equal([false, true, false, true], [shared.retired?, shared.retire, shared.retire, shared.retired?])
    end

    it "closes a connection that no call uses" do
      shared.retire

      assert(wait_for_close)
    end
  end

  describe "#closed?" do
    it "is false until the session has ended" do
      release = Queue.new
      connection = share { release.pop }
      closing = connection.close
      during = connection.closed?
      release << true
      closing.join

      assert_equal([false, true], [during, connection.closed?])
    end
  end

  describe "#call_tool" do
    it "passes the call on" do
      assert_equal(["greet", {a: 1}, :stop], shared.call_tool("greet", {a: 1}) { :stop })
    end
  end

  describe "#reconnect" do
    it "returns the new connection" do
      assert_equal(:fresh, shared.reconnect)
    end
  end

  describe "#close" do
    it "closes a connection that a call still uses, and only once" do
      shared.acquire
      2.times { shared.close.join }
      shared.release

      assert_equal([1, false], [closed.length, shared.acquire])
    end

    it "gives up after its time" do
      connection = share(close_seconds: 0.05) { sleep }

      assert(connection.close.join(2))
    end

    it "does not fail when the server is down" do
      assert(share { raise Faraday::ConnectionFailed, "down" }.close.join)
    end
  end
end
