# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"

describe Lyre::Mcp::Server do
  let(:events) { Queue.new }
  let(:running) { [] }
  let(:clock) { -> { @now } }

  before { @now = 0.0 }

  after do
    events.close
    running.each(&:stop)
  end

  def define_tools(mcp)
    mcp.define_tool(name: "greet", description: "Greets", input_schema: {type: "object"}) do
      MCP::Tool::Response.new([{type: "text", text: "Hello"}])
    end

    McpTestServer.define_wait(mcp, events)
  end

  def run_server(era = :modern, **)
    server = McpTestServer.public_send(era, **) { |mcp| define_tools(mcp) }
    running << server
    server
  end

  def kill(server)
    running.delete(server).stop
  end

  def connect_all(servers, connect_seconds: 5)
    connections = servers.transform_values { |server| Lyre::Mcp::Connection.new(url: server.url, timeout: 5) }
    Lyre::Mcp::Server.connect_all(connections, clock:, connect_seconds:)
  end

  def connect(server, **) = connect_all({"calendar" => server}, **).first.fetch(0)

  def text_of(result) = result["content"].first["text"]

  def greet(connected) = text_of(connected.call_tool("greet", {}) { false })

  def methods_seen(server) = server.requests.map { |request| request.body&.fetch("method") || request.verb }

  def calls(server) = methods_seen(server).count("tools/call")

  def status(code) = -> (_request) { [code, {}, []] }

  def slow
    lambda do |_request|
      sleep(1)
      events << :answered
      [500, {}, []]
    end
  end

  describe ".connect_all" do
    it "returns the servers that work, with their tools, when another is down" do
      dead = run_server
      kill(dead)
      connected, _problems = connect_all({"calendar" => dead, "notes" => run_server})

      assert_equal([["notes", %w[greet wait]]], connected.map { |server| [server.name, server.tools.map(&:name)] })
    end

    it "returns a problem for each server that is down" do
      dead = run_server
      kill(dead)
      _connected, problems = connect_all({"calendar" => dead, "notes" => run_server})
      starts = problems.map { |problem| problem[/\A.*: Failed to open TCP connection/] }

      assert_equal(
        ["MCP server \"calendar\" could not be connected, so its tools are missing: Failed to open TCP connection"],
        starts
      )
    end

    it "gives up on a server that does not answer in time" do
      hanging = run_server(answers: {"server/discover" => slow})
      result = connect_all({"calendar" => hanging}, connect_seconds: 0.2)
      problem = "MCP server \"calendar\" could not be connected, so its tools are missing: no answer within 0.2 seconds"

      assert_equal([[], [problem]], result)
    end

    it "gives up on a server that does not list its tools" do
      refuse = -> (request) { McpTestServer.json_rpc(request, error: {code: -32_601, message: "Method not found"}) }
      result = connect_all({"calendar" => run_server(answers: {"tools/list" => refuse})})
      problem = "MCP server \"calendar\" could not be connected, so its tools are missing: Method not found"

      assert_equal([[], [problem]], result)
    end

    it "keeps a server's error message on one line, without its escape codes" do
      error = {code: -32_603, message: "broken\n\e[2JMCP server \"other\" is fine"}
      refuse = -> (request) { McpTestServer.json_rpc(request, error:) }
      _connected, problems = connect_all({"calendar" => run_server(answers: {"tools/list" => refuse})})

      assert_equal(
        [
          "MCP server \"calendar\" could not be connected, so its tools are missing: " \
            "broken [2JMCP server \"other\" is fine"
        ],
        problems
      )
    end
  end

  describe "with secrets" do
    let(:secret) { "s3/cr et+é" }
    let(:encoded) { "s3%2Fcr%20et%2B%C3%A9" }
    let(:in_query) { "s3%2Fcr+et%2B%C3%A9" }
    let(:traces) { %w[s3 header-key] }

    def connect_with_secrets(server)
      connection = Lyre::Mcp::Connection.new(
        url: "#{server.url}/#{encoded}?api_key=#{encoded}",
        timeout: 5,
        headers: {"X-Key" => "header-key"},
        secrets: [secret, "header-key"]
      )
      Lyre::Mcp::Server.connect_all({"calendar" => connection}, clock:, connect_seconds: 5)
    end

    def refuse(message:, data: nil)
      -> (request) { McpTestServer.json_rpc(request, error: {code: -32_602, message:, data:}) }
    end

    def refused_without_traces?(text)
      text.include?("Connection refused") && traces.none? { |trace| text.include?(trace) }
    end

    it "sends the secrets in the path and in a parameter" do
      server = run_server
      connect_with_secrets(server)

      assert_equal([["/mcp/#{encoded}", "api_key=#{in_query}"]], server.targets.uniq)
    end

    it "does not print them when the connection is refused" do
      dead = run_server
      kill(dead)
      _connected, problems = connect_with_secrets(dead)

      assert(refused_without_traces?(problems.join))
    end

    it "puts [secret] in their place when connecting answers with a status 500" do
      server = run_server(answers: {"tools/list" => status(500)})
      _connected, problems = connect_with_secrets(server)

      assert_equal(
        [
          "MCP server \"calendar\" could not be connected, so its tools are missing: the server responded with " \
            "status 500 for POST #{server.url}/[secret]?api_key=[secret]"
        ],
        problems
      )
    end

    it "puts [secret] in their place when a call answers with a status 500" do
      server = run_server(answers: {"tools/call" => status(500)})
      text = greet(connect_with_secrets(server).first.fetch(0))

      assert_match(%r{status 500 for POST #{server.url}/\[secret\]\?api_key=\[secret\]\z}, text)
    end

    it "does not print them when the connection for a call is refused" do
      server = run_server
      connected = connect_with_secrets(server).first.fetch(0)
      kill(server)

      assert(refused_without_traces?(greet(connected)))
    end

    it "puts [secret] in their place when a JSON-RPC error repeats them" do
      answer = refuse(message: "no user #{secret}", data: "/mcp/#{encoded} with header-key")
      connected = connect_with_secrets(run_server(answers: {"tools/call" => answer})).first.fetch(0)

      assert_equal("no user [secret]: /mcp/[secret] with [secret]", greet(connected))
    end

    it "leaves no part of a secret where a long message is cut" do
      answer = refuse(message: "#{"x" * 298}#{secret}")
      connected = connect_with_secrets(run_server(answers: {"tools/call" => answer})).first.fetch(0)

      assert_equal("#{"x" * 298}[s", greet(connected))
    end
  end

  describe ".one_line" do
    it "replaces bytes that are not valid text" do
      assert_equal("a\u{FFFD}b", Lyre::Mcp::Server.one_line("a\xFFb"))
    end

    it "puts one space for each run of line breaks, spaces and control characters" do
      assert_equal("a b [2J c d", Lyre::Mcp::Server.one_line("a\r\n \tb\e[2J\u{2028}c\u{9B}d"))
    end

    it "cuts the text to 300 characters" do
      assert_equal("x" * 300, Lyre::Mcp::Server.one_line("x" * 301))
    end
  end

  describe "#call_tool" do
    it "reconnects and repeats the call when the session expired" do
      server = run_server(:legacy)
      connected = connect(server)
      kill(server)
      restarted = run_server(:legacy, port: server.port)
      text = greet(connected)

      assert_equal(
        ["Hello", %w[tools/call server/discover initialize notifications/initialized tools/call]],
        [text, methods_seen(restarted)]
      )
    end

    it "does not repeat the call when it is stopped while it reconnects, and reconnects for the next one" do
      server = run_server(:legacy)
      connected = connect(server)
      kill(server)
      restarted = run_server(:legacy, port: server.port, answers: {"server/discover" => slow})
      result = connected.call_tool("greet", {}) { methods_seen(restarted).include?("server/discover") }

      sent = calls(restarted)
      greet(connected)

      assert_equal(
        [nil, 1, %w[notifications/initialized tools/call]],
        [result, sent, methods_seen(restarted).last(2)]
      )
    end

    it "starts no pause when the call is stopped" do
      connected = connect(run_server)
      stopped = connected.call_tool("wait", {}) { !events.empty? }

      assert_equal([nil, "Hello"], [stopped, greet(connected)])
    end

    it "starts no pause when the time is up" do
      connected = connect(run_server)
      result = begin
        Timeout.timeout(0.3, Riffer::TimeoutError) { connected.call_tool("wait", {}) { false } }
      rescue Riffer::TimeoutError
        :time_is_up
      end

      assert_equal([:time_is_up, "Hello"], [result, greet(connected)])
    end

    it "passes on why the server refused a call, and starts no pause" do
      connected = connect(run_server)
      result = connected.call_tool("nope", {}) { false }

      assert_equal(
        [true, "Invalid params: Tool not found: nope", "Hello"],
        [result["isError"], text_of(result), greet(connected)]
      )
    end

    it "keeps the reason for a refused call on one line, without its escape codes" do
      error = {code: -32_602, message: "Invalid\nparams", data: "\e[2Jno such tool"}
      refuse = -> (request) { McpTestServer.json_rpc(request, error:) }

      assert_equal("Invalid params: [2Jno such tool", greet(connect(run_server(answers: {"tools/call" => refuse}))))
    end

    it "leaves out a reason that is not a text" do
      error = {code: -32_602, message: "Invalid params", data: {"tool" => "greet"}}
      refuse = -> (request) { McpTestServer.json_rpc(request, error:) }

      assert_equal("Invalid params", greet(connect(run_server(answers: {"tools/call" => refuse}))))
    end

    it "says that a question to the user is not supported, and starts no pause" do
      ask = {resultType: "input_required", inputRequests: {q: {method: "elicitation/create", params: {}}}}
      connected = connect(run_server(answers: {"tools/call" => -> (r) { McpTestServer.json_rpc(r, result: ask) }}))
      answers = Array.new(2) { greet(connected) }

      assert_equal(["The tool asks for user input, which is not supported."], answers.uniq)
    end

    it "does not reconnect when the call is already stopped" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      restarted = run_server(port: server.port)
      @now = 1.0
      result = connected.call_tool("greet", {}) { true }

      assert_equal([nil, []], [result, restarted.requests])
    end

    it "fails at once until the pause is over" do
      server = run_server(answers: {"tools/call" => status(500)})
      connected = connect(server)
      greet(connected)
      @now = 0.5
      sent = server.requests.length
      message = greet(connected)

      assert_equal(
        ["MCP server \"calendar\" is down. The next try is possible in 1 seconds.", sent],
        [message, server.requests.length]
      )
    end

    it "pauses twice as long after each failure, up to 5 minutes" do
      server = run_server
      connected = connect(server)
      kill(server)
      pauses = Array.new(11) do
        greet(connected)
        seconds = greet(connected)[/in (\d+) seconds/, 1].to_i
        @now += seconds
        seconds
      end

      assert_equal([1, 2, 4, 8, 16, 32, 64, 128, 256, 300, 300], pauses)
    end

    it "is stopped while it reconnects" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      hanging = run_server(port: server.port, answers: {"server/discover" => slow})
      @now = 1.0
      result = connected.call_tool("greet", {}) { hanging.requests.any? }

      assert_equal([nil, 0, 0], [result, calls(hanging), events.length])
    end

    %i[modern legacy].each do |era|
      it "works again when a #{era} server comes back" do
        server = run_server(era)
        connected = connect(server)
        kill(server)
        failure = greet(connected)[/Connection refused/]
        run_server(era, port: server.port)
        @now = 1.0

        assert_equal(["Connection refused", "Hello"], [failure, greet(connected)])
      end
    end

    it "repeats the call only once when the session expires again" do
      server = run_server(:legacy, answers: {"tools/call" => status(404)})
      failure = greet(connect(server))[/failed during the call/]

      assert_equal(["failed during the call", 2], [failure, calls(server)])
    end

    it "starts with a short pause again after a success" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      @now = 1.0
      restarted = run_server(port: server.port)
      greet(connected)
      kill(restarted)
      greet(connected)

      assert_match(/in 1 seconds/, greet(connected))
    end

    it "sends a failed call only once" do
      server = run_server(answers: {"tools/call" => status(500)})
      result = connect(server).call_tool("greet", {}) { false }
      failure = text_of(result)[/\A[^:]*/]

      assert_equal(
        [true, "MCP server \"calendar\" failed during the call, which may still have taken effect", 1],
        [result["isError"], failure, calls(server)]
      )
    end

    it "names the server when its answer is malformed" do
      server = run_server(answers: {"tools/call" => -> (request) { McpTestServer.json_rpc(request) }})

      assert_match(/\AMCP server "calendar" failed .*: the answer to greet has no result\z/, greet(connect(server)))
    end

    it "says that the call was not sent when the server is still down after the pause" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      @now = 1.0

      assert_match(/\AMCP server "calendar" could not be reached, so the call was not sent: /, greet(connected))
    end

    it "gives up reconnecting to a server that does not answer in time" do
      server = run_server
      connected = connect(server, connect_seconds: 0.3)
      kill(server)
      greet(connected)
      run_server(port: server.port, answers: {"server/discover" => slow})
      @now = 1.0

      assert_match(/the call was not sent: no answer within 0.3 seconds\z/, greet(connected))
    end
  end

  describe "#close" do
    it "ends the session" do
      server = run_server(:legacy)
      connect(server).close

      assert_equal("DELETE", methods_seen(server).last)
    end

    it "does not fail when the server is down" do
      server = run_server(:legacy)
      connected = connect(server)
      kill(server)

      assert_nil(connected.close)
    end

    it "gives up on a server that does not answer in time" do
      connect(run_server(:legacy, answers: {"DELETE" => slow}), connect_seconds: 0.4).close

      assert_empty(events)
    end
  end
end
