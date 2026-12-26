# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"

describe Lyre::Mcp::Connection do
  let(:events) { Queue.new }

  def serve(server, headers: {}, timeout: 5)
    connection = Lyre::Mcp::Connection.new(url: server.url, headers:, timeout:)
    connection.connect
    yield(connection)
  ensure
    events.close
    connection&.close
    server.stop
  end

  def define_add(mcp)
    schema = {type: "object", properties: {a: {type: "integer"}, b: {type: "integer"}}, required: %w[a b]}
    mcp.define_tool(name: "add", description: "Adds two numbers", input_schema: schema) do |a:, b:|
      MCP::Tool::Response.new([{type: "text", text: (a + b).to_s}])
    end
  end

  def define_tools(mcp)
    define_add(mcp)
    McpTestServer.define_wait(mcp, events)
  end

  def seen_by_server = Array.new(2) { events.pop(timeout: 5) }

  def modern(**) = McpTestServer.modern(**) { |mcp| define_tools(mcp) }

  def legacy(**) = McpTestServer.legacy(**) { |mcp| define_tools(mcp) }

  def in_session(requests)
    requests.map { |request| [request.body&.fetch("method") || request.verb, request.headers.key?("mcp-session-id")] }
  end

  def with_proxy(url)
    names = %w[http_proxy https_proxy no_proxy NO_PROXY]
    before = names.to_h { |name| [name, ENV.fetch(name, nil)] }
    ENV.update("http_proxy" => url, "https_proxy" => url, "no_proxy" => nil, "NO_PROXY" => nil)
    yield
  ensure
    ENV.update(before)
  end

  def try_to_connect(url)
    Lyre::Mcp::Connection.new(url:, timeout: 1).connect
  rescue MCP::Client::RequestHandlerError
    nil
  end

  describe "#connect" do
    %w[http HTTP].each do |scheme|
      it "sends nothing for a plain #{scheme} url to the environment's proxy" do
        proxy = modern
        with_proxy(proxy.url) { try_to_connect("#{scheme}://notes.internal/mcp") }

        assert_empty(proxy.requests)
      ensure
        proxy.stop
      end
    end

    it "tells the environment's proxy only the host of an https url" do
      proxy = TCPServer.new("127.0.0.1", 0)
      first_line = Thread.new do
        client = proxy.accept
        proxy.close
        client.gets.tap { client.close }
      end

      with_proxy("http://127.0.0.1:#{proxy.addr[1]}") { try_to_connect("https://notes.internal/mcp") }

      assert_equal("CONNECT notes.internal:443 HTTP/1.1\r\n", first_line.value)
    end

    it "uses no session on a server without a handshake" do
      server = modern
      serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) { false } }

      assert_equal([["server/discover", false], ["tools/call", false]], in_session(server.requests))
    end

    it "uses a session, and ends it, on a server that needs a handshake" do
      server = legacy
      serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) { false } }

      assert_equal(
        [
          ["server/discover", false],
          ["initialize", false],
          ["notifications/initialized", true],
          ["tools/call", true],
          ["DELETE", true]
        ],
        in_session(server.requests)
      )
    end

    it "introduces itself as Lyre without a handshake" do
      server = modern
      serve(server) { nil }
      client = server.requests.first.body.dig("params", "_meta", "io.modelcontextprotocol/clientInfo")

      assert_equal({"name" => "lyre", "version" => Lyre::VERSION}, client)
    end

    it "introduces itself as Lyre in the handshake" do
      server = legacy
      serve(server) { nil }
      handshake = server.requests.find { |request| request.body&.fetch("method") == "initialize" }

      assert_equal({"name" => "lyre", "version" => Lyre::VERSION}, handshake.body.dig("params", "clientInfo"))
    end

    it "sends its headers with every request" do
      server = legacy
      serve(server, headers: {"Authorization" => "Bearer secret"}, &:tools)

      assert_equal(["Bearer secret"], server.requests.map { |request| request.headers["authorization"] }.uniq)
    end
  end

  %i[modern legacy].each do |era|
    describe "with a #{era} server" do
      let(:server) { public_send(era) }

      it "lists the tools" do
        tool = serve(server, &:tools).first

        assert_equal(["add", "Adds two numbers", %w[a b]], [tool.name, tool.description, tool.input_schema["required"]])
      end

      it "calls a tool" do
        result = serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) { false } }

        assert_equal([{"type" => "text", "text" => "3"}], result["content"])
      end

      it "sends nothing when the call is already stopped" do
        serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) { true } }

        refute_includes(server.requests.map { |request| request.body&.fetch("method") }, "tools/call")
      end

      it "stops the call on the server when asked to" do
        serve(server) do |connection|
          result = connection.call_tool("wait", {}) { !events.empty? }

          assert_equal([nil, :started, :cancelled], [result, *seen_by_server])
        end
      end

      it "stops the call on the server when an exception interrupts it" do
        serve(server) do |connection|
          result = begin
            Timeout.timeout(0.3) { connection.call_tool("wait", {}) { false } }
          rescue Timeout::Error
            :interrupted
          end

          assert_equal(%i[interrupted started cancelled], [result, *seen_by_server])
        end
      end

      it "still works after a stopped call" do
        result = serve(server) do |connection|
          connection.call_tool("wait", {}) { !events.empty? }
          connection.call_tool("add", {a: 1, b: 2}) { false }
        end

        assert_equal([{"type" => "text", "text" => "3"}], result["content"])
      end

      it "raises the error a server answers with" do
        serve(server) do |connection|
          assert_raises(MCP::Client::ServerError) { connection.call_tool("nope", {}) { false } }
        end
      end

      it "gives up a little after its timeout" do
        serve(public_send(era, answers: {"tools/call" => -> (_request) { sleep(1) }}), timeout: 0.2) do |connection|
          result = begin
            connection.call_tool("add", {}) { false }
          rescue MCP::Client::RequestHandlerError => e
            e.original_error
          end

          assert_instance_of(Faraday::TimeoutError, result)
        end
      end
    end
  end

  describe "#reconnect" do
    def add_on_both(server)
      serve(server) do |connection|
        fresh = connection.reconnect
        [connection, fresh].map { |each| each.call_tool("add", {a: 1, b: 2}) { false }["content"].first["text"] }
      ensure
        fresh&.close
      end
    end

    it "opens a second session and keeps the first" do
      server = legacy
      texts = add_on_both(server)
      calls = server.requests.select { |request| request.body&.fetch("method") == "tools/call" }

      assert_equal([%w[3 3], 2], [texts, calls.map { |call| call.headers["mcp-session-id"] }.uniq.length])
    end

    it "sends the same headers" do
      server = legacy
      serve(server, headers: {"Authorization" => "Bearer secret"}) { |connection| connection.reconnect.close }

      assert_equal(["Bearer secret"], server.requests.map { |request| request.headers["authorization"] }.uniq)
    end

    it "still sends the arguments that a tool wants as headers" do
      schema = {type: "object", properties: {city: {type: "string", "x-mcp-header": "City"}}}
      list = lambda do |request|
        McpTestServer.json_rpc(request, result: {tools: [{name: "forecast", inputSchema: schema}]})
      end

      answer = -> (request) { McpTestServer.json_rpc(request, result: {content: []}) }
      server = modern(answers: {"tools/list" => list, "tools/call" => answer})
      serve(server) { |connection| connection.reconnect.call_tool("forecast", {city: "Bern"}) { false } }

      assert_equal("Bern", server.requests.last.headers["mcp-param-city"])
    end
  end

  describe "#call_tool" do
    {
      404 => MCP::Client::SessionExpiredError,
      400 => MCP::Client::SessionExpiredError,
      500 => MCP::Client::RequestHandlerError
    }.each do |status, error|
      it "raises #{error.name[/\w+\z/]} when another call found the session expired and the server answers #{status}" do
        statuses = [404, status]
        serve(legacy(answers: {"tools/call" => -> (_request) { [statuses.shift, {}, []] }})) do |connection|
          raised = Array.new(2) do
            connection.call_tool("add", {a: 1, b: 2}) { false }
          rescue MCP::Client::RequestHandlerError => e
            e.class
          end

          assert_equal([MCP::Client::SessionExpiredError, error], raised)
        end
      end
    end

    it "does not wait for a server that asks it to come back after its timeout" do
      later = lambda { |_request|
        [200, {"content-type" => "text/event-stream"}, ["id: 1\nretry: 1000\ndata:\n\n"]]
      }
      server = legacy(answers: {"tools/call" => later})
      came_back = -> { server.requests.map(&:verb).include?("GET") }
      serve(server, timeout: 0.2) do |connection|
        connection.call_tool("add", {}, &came_back)
      rescue MCP::Client::RequestHandlerError
        nil
      end

      refute_predicate(came_back, :call)
    end

    {
      "an empty answer" => -> (_request) { [202, {}, []] },
      "an answer without a result" => -> (request) { McpTestServer.json_rpc(request) },
      "a result that is not an object" => -> (request) { McpTestServer.json_rpc(request, result: "3") }
    }.each do |malformed, answer|
      it "refuses #{malformed}" do
        serve(modern(answers: {"tools/call" => answer})) do |connection|
          assert_raises_with_message(MCP::Client::ValidationError, "the answer to add has no result") do
            connection.call_tool("add", {a: 1, b: 2}) { false }
          end
        end
      end
    end
  end
end
