# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"
require "support/offered_episode"

describe Lyre::Extensions::Mcp do
  let(:running) { [] }

  after { running.each(&:stop) }

  def run_server(*tool_names)
    server = McpTestServer.modern do |mcp|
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
    Lyre::Mcp::Server.connect_all(connections, clock: -> { 0.0 })
  end

  def settings(name, allow: [], ask: [], timeout: 5, max_result: 100)
    Lyre::Config::Server.new(
      name:,
      url: "http://unused",
      headers: {},
      secrets: [],
      oauth: nil,
      allow:,
      ask:,
      timeout:,
      max_result:
    )
  end

  def tools_of(offer, episode = nil)
    registrar = offer.extension.call(episode).trial({})

    assert_instance_of(Riffer::Rig::Registrar, registrar)
    registrar.tools
  end

  def tool(name, description: "Runs", input_schema: {"type" => "object"})
    MCP::Client::Tool.new(name:, description:, input_schema:)
  end

  def offer(*tools, allow: ["*"])
    connection = Lyre::Mcp::Connection.new(url: "http://unused", timeout: 5)
    server = Lyre::Mcp::Server.new(name: "notes", connection:, listing: listing(*tools), clock: -> { 0.0 })
    offer = Lyre::Extensions::Mcp.call([server], [settings("notes", allow:)])
    [tools_of(offer).keys, offer.left_out]
  end

  def listing(*tools, problem: nil) = Lyre::Mcp::Server::Listing.new(tools:, problem:)

  def definitions(*tools, allow: ["*"])
    connection = Lyre::Mcp::Connection.new(url: "http://unused", timeout: 5)
    server = Lyre::Mcp::Server.new(name: "notes", connection:, listing: listing(*tools), clock: -> { 0.0 })
    Lyre::Extensions::Mcp.call([server], [settings("notes", allow:)]).definitions
  end

  def notice(name, reason) = "MCP tool #{name} of server \"notes\" was left out: #{reason}"

  def calls(server) = server.requests.count { |request| request.body&.fetch("method") == "tools/call" }

  describe "the images of the tools" do
    def hooks(episode)
      offer = Lyre::Extensions::Mcp.call([], [], images: true)
      offer.extension.call(episode).trial({}).hooks
    end

    it "asks the model without one more message when no tool returned an image" do
      messages = []

      hooks(nil).fetch(:before_request).each do |hook|
        assert_equal(messages, hook.call(Riffer::Rig::Events::BeforeRequest.new(messages)))
      end
    end

    it "changes nothing of the prompt that starts a turn" do
      assert_equal([nil], hooks(nil).fetch(:before_prompt).map { |hook| hook.call(nil) })
    end
  end

  describe ".call" do
    [nil, 5, "", " ", "caf\xE9"].each do |name|
      it "leaves out a tool with the name #{name.inspect}, whatever the rules" do
        notice = notice(name.to_s.scrub.inspect, "its name is not a non-empty string")

        assert_equal([[], [notice]], offer(tool(name), allow: []))
      end
    end

    it "keeps a name in a notice on one line, without its escape codes" do
      notice = notice("\"say [2J\\\"hello\"", "its input schema is not an object with \"type\": \"object\"")

      assert_equal([[], [notice]], offer(tool("say\n\e[2J\"hello", input_schema: nil)))
    end

    it "cuts a name in a notice to 64 characters" do
      notice = notice("\"#{"a" * 64}\"", "its name with the server's is longer than 64 characters")

      assert_equal([[], [notice]], offer(tool("a" * 300)))
    end

    it "takes a name of up to 64 characters, counted with the server's" do
      longest = "a" * 57
      names, notices = offer(tool(longest), tool("#{longest}a"))

      assert_equal([["notes__#{longest}"], 1], [names, notices.length])
    end

    ["a string", nil, {}, {"type" => "string"}].each do |input_schema|
      it "leaves out a tool with the input schema #{input_schema.inspect}" do
        notice = notice("\"read\"", "its input schema is not an object with \"type\": \"object\"")

        assert_equal([[], [notice]], offer(tool("read", input_schema:)))
      end
    end

    it "takes a definition of up to 20,000 characters as JSON" do
      rest = JSON.generate(["fits", "", {type: "object"}]).length
      fitting = tool("fits", description: "a" * (20_000 - rest))
      too_long = tool("long", description: "a" * (20_001 - rest))
      notice = notice("\"long\"", "its definition is longer than 20000 characters")

      assert_equal([["notes__fits"], [notice]], offer(fitting, too_long))
    end

    it "leaves out a tool whose definition is not valid UTF-8" do
      notice = notice("\"read\"", "its definition is not valid UTF-8")

      assert_equal([[], [notice]], offer(tool("read", description: "caf\xE9")))
    end

    it "leaves out every tool that shares a name, also when one of them can't be used anyway" do
      shared = "another tool has the same name, \"notes__say_hi\""
      schema = "its input schema is not an object with \"type\": \"object\""
      notices = [notice("\"say.hi\"", shared), notice("\"say_hi\"", schema)]

      assert_equal([["notes__read"], notices], offer(tool("say.hi"), tool("say_hi", input_schema: nil), tool("read")))
    end

    it "leaves out tools of different servers that share a name" do
      servers = connect({"a" => run_server("b__c", "d"), "a__b" => run_server("c")})
      offer = Lyre::Extensions::Mcp.call(
        servers,
        [settings("a", allow: ["*"]), settings("a__b", allow: ["*"])]
      )

      assert_equal([["a__d"], 2], [tools_of(offer).keys, offer.left_out.length])
    end

    it "tells the problem of each server that is down" do
      connection = Lyre::Mcp::Connection.new(url: "http://unused", timeout: 5)
      listings = {"notes" => listing(problem: "It is down."), "calendar" => listing}
      servers = listings.map do |name, listing|
        Lyre::Mcp::Server.new(name:, connection:, listing:, clock: -> { 0.0 })
      end

      offer = Lyre::Extensions::Mcp.call(servers, [settings("notes"), settings("calendar")])

      assert_equal({"notes" => "It is down."}, offer.down)
    end

    it "gives equal definitions for the same tools in another order" do
      assert_equal(definitions(tool("read"), tool("write")), definitions(tool("write"), tool("read")))
    end

    it "gives equal definitions when only a tool that no rule allows is added" do
      allow = ["read"]

      assert_equal(definitions(tool("read"), allow:), definitions(tool("read"), tool("delete"), allow:))
    end

    {description: "Reads", input_schema: {"type" => "object", "required" => ["id"]}}.each do |part, value|
      it "gives other definitions when the #{part} of a tool changes" do
        refute_equal(definitions(tool("read")), definitions(tool("read", part => value)))
      end
    end

    it "names the extension mcp" do
      assert_equal("mcp", Lyre::Extensions::Mcp.call([], []).extension.call(nil).name)
    end

    it "leaves out a hidden tool, also when its name would clash" do
      servers = connect({"notes" => run_server("say.hello", "say_hello", "delete")})
      offer = Lyre::Extensions::Mcp.call(servers, [settings("notes", allow: ["say.hello"])])

      assert_equal([["notes__say_hello"], []], [tools_of(offer).keys, offer.left_out])
    end

    def call_asking(offer, episode)
      tool = tools_of(offer, episode).fetch("notes__delete")
      tool.new.call_with_validation(context: Riffer::Agent::Context.new)
    end

    it "calls no tool that asks where nobody can approve it" do
      server = run_server("delete")
      offer = Lyre::Extensions::Mcp.call(connect({"notes" => server}), [settings("notes", ask: ["delete"])])
      response = call_asking(offer, nil)

      assert_equal(
        [true, Lyre::Mcp::AskingServer::ANSWERS.fetch(:unattended), 0],
        [response.error?, response.content, calls(server)]
      )
    end

    it "gives a tool that asks the time to wait for the answer on top of its own" do
      offer = Lyre::Extensions::Mcp.call(
        connect({"notes" => run_server("delete")}),
        [settings("notes", ask: ["delete"], timeout: 0.5)],
        approval_seconds: 5
      )
      deletion = Lyre::Mcp::AskedTool.new(
        identifier: "notes__delete",
        server: "notes",
        name: "delete",
        patterns: ["delete"]
      )
      asked = []
      approve = lambda do |*question|
        asked << question
        sleep(0.6)
        :allowed
      end

      chat = OfferedEpisode.chat(approve:)
      episode = Lyre::Extensions::Episode.new(
        id: "a",
        sessions: nil,
        learned: nil,
        source: nil,
        clock: nil,
        run_ruby: nil,
        chat:
      )
      response = call_asking(offer, episode)

      assert_equal(
        [
          "delete ran",
          [["Allow `delete` on \"notes\" without arguments? Answer \"yes\" to allow it.", deletion, 5]]
        ],
        [response.content, asked]
      )
    end

    it "calls an allowed tool on its own server" do
      servers = {"notes" => run_server("read"), "calendar" => run_server("read")}
      offer = Lyre::Extensions::Mcp.call(
        connect(servers),
        servers.keys.map { |name|
          settings(name, allow: ["read"])
        }
      )
      response = tools_of(offer)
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

      assert_equal([2.0, "read"], [tool.timeout, response.content.lines.first.chomp])
    end
  end
end
