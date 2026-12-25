# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"

describe Lyre::Mcp::Connection do
  def serve(server, headers: {})
    connection = Lyre::Mcp::Connection.new(url: server.url, headers:)
    connection.connect
    yield(connection)
  ensure
    connection&.close
    server.stop
  end

  def define_add(mcp)
    schema = {type: "object", properties: {a: {type: "integer"}, b: {type: "integer"}}, required: %w[a b]}
    mcp.define_tool(name: "add", description: "Adds two numbers", input_schema: schema) do |a:, b:|
      MCP::Tool::Response.new([{type: "text", text: (a + b).to_s}])
    end
  end

  def modern(**) = McpTestServer.modern(**) { |mcp| define_add(mcp) }

  def legacy(**) = McpTestServer.legacy(**) { |mcp| define_add(mcp) }

  def in_session(requests)
    requests.map { |request| [request.body&.fetch("method") || request.verb, request.headers.key?("mcp-session-id")] }
  end

  describe "#connect" do
    it "uses no session on a server without a handshake" do
      server = modern
      serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) }

      assert_equal([["server/discover", false], ["tools/call", false]], in_session(server.requests))
    end

    it "uses a session, and ends it, on a server that needs a handshake" do
      server = legacy
      serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) }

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
        result = serve(server) { |connection| connection.call_tool("add", {a: 1, b: 2}) }

        assert_equal([{"type" => "text", "text" => "3"}], result["content"])
      end
    end
  end

  describe "#call_tool" do
    {
      "an empty answer" => -> (_request) { [202, {}, []] },
      "an answer without a result" => -> (request) { McpTestServer.json_rpc(request) },
      "a result that is not an object" => -> (request) { McpTestServer.json_rpc(request, result: "3") }
    }.each do |malformed, answer|
      it "refuses #{malformed}" do
        serve(modern(answers: {"tools/call" => answer})) do |connection|
          assert_raises_with_message(MCP::Client::ValidationError, "the answer to add has no result") do
            connection.call_tool("add", {a: 1, b: 2})
          end
        end
      end
    end
  end
end
