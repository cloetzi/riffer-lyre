# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"

describe Lyre::Extensions::Mcp do
  let(:running) { [] }

  after { running.each(&:stop) }

  def run_server(*tool_names, answers: {})
    server = McpTestServer.modern(answers:) do |mcp|
      tool_names.each do |name|
        mcp.define_tool(name:, description: "Runs", input_schema: {type: "object"}) do
          MCP::Tool::Response.new([{type: "text", text: "#{name} ran"}])
        end
      end
    end

    running << server
    server
  end

  def connect(servers)
    connections = servers.transform_values { |server| Lyre::Mcp::Connection.new(url: server.url, timeout: 5) }
    Lyre::Mcp::Server.connect_all(connections, clock: -> { 0.0 }).first
  end

  def settings(name, allow: [], ask: [], timeout: 5, max_result: 100)
    Lyre::Config::Server.new(name:, url: "http://unused", headers: {}, allow:, ask:, timeout:, max_result:)
  end

  def tools_of(extension)
    registrar = extension.trial({})

    assert_instance_of(Riffer::Rig::Registrar, registrar)
    registrar.tools
  end

  def calls(server) = server.requests.count { |request| request.body&.fetch("method") == "tools/call" }

  describe ".call" do
    it "returns a problem naming two tools of one server that would share a name" do
      servers = connect({"notes" => run_server("say.hello", "say_hello")})

      assert_equal(
        "MCP tools \"say.hello\" of server \"notes\" and \"say_hello\" of server \"notes\" would have the same " \
          "name, \"notes__say_hello\"",
        Lyre::Extensions::Mcp.call(servers, [settings("notes", allow: ["say.hello"], ask: ["say_hello"])])
      )
    end

    it "returns a line for each shared name, also between servers" do
      servers = connect({"a" => run_server("b__c", "d.e", "d_e"), "a__b" => run_server("c")})
      problem = Lyre::Extensions::Mcp.call(servers, [settings("a", allow: ["*"]), settings("a__b", allow: ["*"])])

      assert_equal(%w[a__b__c a__d_e], problem.lines.map { |line| line[/"([^"]*)"$/, 1] }.sort)
    end

    it "keeps a tool's name on one line, without its escape codes" do
      tools = ["say\n\e[2Jhello", "say___2Jhello"].map { |name| {name:, inputSchema: {type: "object"}} }
      list = -> (request) { McpTestServer.json_rpc(request, result: {tools:}) }
      servers = connect({"notes" => run_server(answers: {"tools/list" => list})})

      assert_equal(
        "MCP tools \"say [2Jhello\" of server \"notes\" and \"say___2Jhello\" of server \"notes\" would have " \
          "the same name, \"notes__say___2Jhello\"",
        Lyre::Extensions::Mcp.call(servers, [settings("notes", allow: ["*"])])
      )
    end

    it "names the extension mcp" do
      assert_equal("mcp", Lyre::Extensions::Mcp.call([], []).name)
    end

    it "leaves out a hidden tool, also when its name would clash" do
      servers = connect({"notes" => run_server("say.hello", "say_hello", "delete")})
      extension = Lyre::Extensions::Mcp.call(servers, [settings("notes", allow: ["say.hello"])])

      assert_equal(["notes__say_hello"], tools_of(extension).keys)
    end

    it "answers a call to a tool that asks with an error, without calling the server" do
      server = run_server("delete")
      extension = Lyre::Extensions::Mcp.call(connect({"notes" => server}), [settings("notes", ask: ["delete"])])
      response = tools_of(extension)
        .fetch("notes__delete")
        .new
        .call_with_validation(context: Riffer::Agent::Context.new)

      assert_equal(
        [true, Lyre::Mcp::ApprovalRequired.call_tool("delete", {})["content"].first["text"], 0],
        [response.error?, response.content, calls(server)]
      )
    end

    it "calls an allowed tool on its own server" do
      servers = {"notes" => run_server("read"), "calendar" => run_server("read")}
      extension = Lyre::Extensions::Mcp.call(
        connect(servers),
        servers.keys.map { |name|
          settings(name, allow: ["read"])
        }
      )
      response = tools_of(extension)
        .fetch("calendar__read")
        .new
        .call_with_validation(context: Riffer::Agent::Context.new)

      assert_equal(["read ran", 0, 1], [response.content, *servers.values.map { |server| calls(server) }])
    end

    it "applies the time and size limits of the tool's own server" do
      servers = connect({"notes" => run_server("read"), "calendar" => run_server("read")})
      limits = [settings("calendar", allow: ["read"], timeout: 2, max_result: 4), settings("notes", allow: ["read"])]
      tool = tools_of(Lyre::Extensions::Mcp.call(servers, limits)).fetch("calendar__read")
      response = tool.new.call_with_validation(context: Riffer::Agent::Context.new)

      assert_equal([2.0, "read\n[Cut 4 of 8 characters]"], [tool.timeout, response.content])
    end
  end
end
