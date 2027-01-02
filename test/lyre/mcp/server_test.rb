# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"
require "support/signed_in_folder"

describe Lyre::Mcp::Server do
  let(:events) { Queue.new }
  let(:go_on) { Queue.new }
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

  def connect_all(servers, connect_seconds: 5, wait: -> (_seconds) { sleep })
    connections = servers.transform_values { |server| Lyre::Mcp::Connection.new(url: server.url, timeout: 5) }
    Lyre::Mcp::Server.connect_all(connections, clock:, connect_seconds:, wait:)
  end

  def connect(server, **) = connect_all({"calendar" => server}, **).fetch(0)

  def problem_of(server, **) = connect(server, **).listing.problem

  def tool_names(connected) = connected.listing.tools.map(&:name)

  def connect_when_told_to(server, **)
    connected = connect(server, wait: -> (seconds) { (events << seconds) && go_on.pop }, **)
    pauses = events
    [connected, -> { pauses.pop(timeout: 5) }]
  end

  def text_of(result) = result["content"].first["text"]

  def greet(connected) = text_of(connected.call_tool("greet", {}) { false })

  def methods_seen(server) = server.requests.map { |request| request.body&.fetch("method") || request.verb }

  def calls(server) = methods_seen(server).count("tools/call")

  def status(code) = -> (_request) { [code, {}, []] }

  def in_thread(connected, tool_name) = Thread.new { text_of(connected.call_tool(tool_name, {}) { false }) }

  def start_wait(connected)
    call = in_thread(connected, "wait")
    events.pop
    call
  end

  def break_call = -> (request) { [500, {}, []] if request.body.dig("params", "name") == "break" }

  def fail_call(connected) = connected.call_tool("break", {}) { false }

  def after_seconds(seconds)
    lambda do |_request|
      sleep(seconds)
      nil
    end
  end

  def hold_until_both_arrive(status)
    arrived = Queue.new
    lambda do |_request|
      arrived << true
      sleep(0.01) until arrived.length >= 2
      [status, {}, []]
    end
  end

  def wait_until
    Timeout.timeout(5) { sleep(0.01) until yield }
  end

  def slow
    lambda do |_request|
      sleep(1)
      events << :answered
      [500, {}, []]
    end
  end

  describe ".connect_all" do
    it "takes the tools of the servers that work when another is down" do
      dead = run_server
      kill(dead)
      connected = connect_all({"calendar" => dead, "notes" => run_server})

      assert_equal(
        [["calendar", []], ["notes", %w[greet wait]]],
        connected.map { |server| [server.name, tool_names(server)] }
      )
    end

    it "names the problem of each server that is down" do
      dead = run_server
      kill(dead)
      problems = connect_all({"calendar" => dead, "notes" => run_server}).map { |server| server.listing.problem }

      assert_equal(
        [
          "MCP server \"calendar\" could not be connected, so its tools are missing: Failed to open TCP connection",
          nil
        ],
        problems.map { |problem| problem&.slice(/\A.*: Failed to open TCP connection/) }
      )
    end

    it "gives up on a server that does not answer in time" do
      hanging = run_server(answers: {"server/discover" => slow})

      assert_equal(
        "MCP server \"calendar\" could not be connected, so its tools are missing: no answer within 0.2 seconds",
        problem_of(hanging, connect_seconds: 0.2)
      )
    end

    it "gives up on a server that does not list its tools" do
      refuse = -> (request) { McpTestServer.json_rpc(request, error: {code: -32_601, message: "Method not found"}) }

      assert_equal(
        "MCP server \"calendar\" could not be connected, so its tools are missing: Method not found",
        problem_of(run_server(answers: {"tools/list" => refuse}))
      )
    end

    it "keeps a server's error message on one line, without its escape codes" do
      error = {code: -32_603, message: "broken\n\e[2JMCP server \"other\" is fine"}
      refuse = -> (request) { McpTestServer.json_rpc(request, error:) }

      assert_equal(
        "MCP server \"calendar\" could not be connected, so its tools are missing: " \
          "broken [2JMCP server \"other\" is fine",
        problem_of(run_server(answers: {"tools/list" => refuse}))
      )
    end

    %i[modern legacy].each do |era|
      it "takes the tools of a #{era} server that comes back, and can call them" do
        server = run_server(era)
        kill(server)
        connected, pause = connect_when_told_to(server)
        @now = pause.call
        run_server(era, port: server.port)
        go_on << true
        wait_until { connected.listing.problem.nil? }

        assert_equal([%w[greet wait], "Hello"], [tool_names(connected), greet(connected)])
      end
    end

    it "tries again after pauses that grow like those after a failed call" do
      server = run_server
      kill(server)
      connected, pause = connect_when_told_to(server)
      pauses = Array.new(11) do
        seconds = pause.call
        @now += seconds
        go_on << true
        seconds
      end

      connected.close

      assert_equal([1, 2, 4, 8, 16, 32, 64, 128, 256, 300, 300], pauses)
    end

    it "does not wait when the pause is already over" do
      server = run_server(answers: {"tools/list" => status(500)})
      times = [0.0, 5.0]
      connection = Lyre::Mcp::Connection.new(url: server.url, timeout: 5)
      wait = -> (seconds) { (events << seconds) && sleep }
      Lyre::Mcp::Server.connect_all({"calendar" => connection}, clock: -> { times.shift }, wait:)

      assert_in_delta(0.0, events.pop(timeout: 5))
    end

    it "starts with a short pause again once the server came back" do
      server = run_server
      kill(server)
      connected, pause = connect_when_told_to(server)
      2.times do
        @now += pause.call
        go_on << true
      end

      pause.call
      restarted = run_server(port: server.port)
      go_on << true
      wait_until { connected.listing.problem.nil? }
      @now += 4
      kill(restarted)
      greet(connected)

      assert_match(/in 1 seconds/, greet(connected))
    end

    it "ends the session of a try that got no tools" do
      server = run_server(:legacy, answers: {"tools/list" => status(500)})
      _connected, pause = connect_when_told_to(server)
      pause.call
      go_on << true
      pause.call
      wait_until { methods_seen(server).count("DELETE") == 2 }

      assert_equal(2, methods_seen(server).count("initialize"))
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
      wait = -> (_seconds) { sleep }
      Lyre::Mcp::Server.connect_all({"calendar" => connection}, clock:, connect_seconds: 5, wait:).fetch(0)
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
      problem = connect_with_secrets(dead).listing.problem

      assert(refused_without_traces?(problem))
    end

    it "puts [secret] in their place when connecting answers with a status 500" do
      server = run_server(answers: {"tools/list" => status(500)})

      assert_equal(
        "MCP server \"calendar\" could not be connected, so its tools are missing: the server responded with " \
          "status 500 for POST #{server.url}/[secret]?api_key=[secret]",
        connect_with_secrets(server).listing.problem
      )
    end

    it "puts [secret] in their place when a call answers with a status 500" do
      server = run_server(answers: {"tools/call" => status(500)})
      text = greet(connect_with_secrets(server))

      assert_match(%r{status 500 for POST #{server.url}/\[secret\]\?api_key=\[secret\]\z}, text)
    end

    it "puts [secret] in their place when reconnecting answers with a status 500" do
      server = run_server
      connected = connect_with_secrets(server)
      kill(server)
      greet(connected)
      run_server(port: server.port, answers: {"server/discover" => status(500), "initialize" => status(500)})
      @now = 1.0

      assert_match(%r{the call was not sent: .*#{server.url}/\[secret\]\?api_key=\[secret\]\z}, greet(connected))
    end

    it "does not print them when the connection for a call is refused" do
      server = run_server
      connected = connect_with_secrets(server)
      kill(server)

      assert(refused_without_traces?(greet(connected)))
    end

    it "puts [secret] in their place when a JSON-RPC error repeats them" do
      answer = refuse(message: "no user #{secret}", data: "/mcp/#{encoded} with header-key")
      connected = connect_with_secrets(run_server(answers: {"tools/call" => answer}))

      assert_equal("no user [secret]: /mcp/[secret] with [secret]", greet(connected))
    end

    it "leaves no part of a secret where a long message is cut" do
      answer = refuse(message: "#{"x" * 298}#{secret}")
      connected = connect_with_secrets(run_server(answers: {"tools/call" => answer}))

      assert_equal("#{"x" * 298}[s", greet(connected))
    end
  end

  describe "with a sign-in" do
    let(:folder) { SignedInFolder.new }
    let(:account) { folder.account }
    let(:connections) { [] }
    let(:needed) { SignedInFolder::NEEDED }

    after do
      connections.each(&:close)
      folder.remove
    end

    def run_guarded(era = :modern, **) = folder.run_server(era, **) { |mcp| define_tools(mcp) }

    def connect_signed_in(server, wait: -> (_seconds) { sleep })
      sign_in = folder.sign_in(server.url)
      connection = Lyre::Mcp::Connection.new(url: server.url, timeout: 5, sign_in:)
      connected = Lyre::Mcp::Server.connect_all({"calendar" => connection}, clock:, connect_seconds: 5, wait:).fetch(0)
      connections << connected
      connected
    end

    def connect_with_token(era = :modern, **)
      server = run_guarded(era, **)
      folder.write(server)
      [server, connect_signed_in(server, wait: -> (seconds) { (events << seconds) && go_on.pop })]
    end

    def sign_in_again(server)
      account.accept_again
      folder.write(server)
      go_on << true
    end

    def refuse_renewals = account.answer = -> { [400, {}, ["{\"error\": \"invalid_grant\"}"]] }

    def state_of(connected) = [connected.listing.problem, tool_names(connected)]

    it "is down and asks the server nothing when nobody has signed in" do
      server = run_guarded

      assert_equal([[needed, []], []], [state_of(connect_signed_in(server)), server.requests])
    end

    it "is down when the server wants more scopes before it connects" do
      account.scope = "tools/list"

      assert_equal([needed, []], state_of(connect_with_token.last))
    end

    it "connects as soon as somebody has signed in, without waiting for a pause" do
      server = run_guarded
      connected = connect_signed_in(server, wait: -> (seconds) { (events << seconds) && go_on.pop })
      go_on << true
      pauses = Array.new(2) { events.pop(timeout: 5) }
      sign_in_again(server)
      wait_until { connected.listing.problem.nil? }

      assert_equal([[2, 2], "Hello"], [pauses, greet(connected)])
    end

    %i[modern legacy].each do |era|
      it "renews the token when a #{era} server refuses it at the start" do
        account.expire
        connected = connect_with_token(era).last

        assert_equal([nil, %w[greet wait], "Hello"], [*state_of(connected), greet(connected)])
      end

      it "renews the token during a call to a #{era} server" do
        _server, connected = connect_with_token(era)
        account.expire

        assert_equal(["Hello", 1], [greet(connected), account.renewals.size])
      end
    end

    it "renews once for two calls at the same moment" do
      _server, connected = connect_with_token
      account.expire
      account.refuse_together(2)

      texts = Array.new(2) { in_thread(connected, "greet") }.map(&:value)

      assert_equal([%w[Hello Hello], 1], [texts, account.renewals.size])
    end

    it "goes down when the renewal is refused, and comes back after a new sign-in" do
      server, connected = connect_with_token
      account.expire
      refuse_renewals
      texts = [greet(connected), greet(connected)]
      down = state_of(connected)
      sign_in_again(server)
      wait_until { connected.listing.problem.nil? }

      assert_equal([[needed, needed], [needed, []], "Hello", 1], [texts, down, greet(connected), account.renewals.size])
    end

    it "can need a sign-in more than once" do
      server, connected = connect_with_token
      refuse_renewals
      states = Array.new(2) do
        account.expire
        greet(connected)
        down = connected.listing.problem
        sign_in_again(server)
        wait_until { connected.listing.problem.nil? }
        down
      end

      assert_equal([needed, needed], states)
    end

    it "connects once when a call does so before it looks for the new sign-in" do
      server = run_guarded
      connected = connect_signed_in(server, wait: -> (_seconds) { (events << Thread.current) && go_on.pop })
      looking = events.pop(timeout: 5)
      folder.write(server)
      text = greet(connected)
      go_on << true
      looking.join(5)

      assert_equal(["Hello", 1], [text, methods_seen(server).count("tools/list")])
    end

    it "goes down when somebody takes the sign-in away" do
      server, connected = connect_with_token
      folder.write(server, tokens: {})

      assert_equal([needed, [needed, []]], [greet(connected), state_of(connected)])
    end

    it "goes down when the renewal is refused while it reads the tools again" do
      _server, connected = connect_with_token
      account.expire
      refuse_renewals
      connected.read_tools_again

      assert_equal([needed, []], state_of(connected))
    end

    it "goes down when the renewal is refused while it reconnects" do
      _server, connected = connect_with_token(answers: {"tools/call" => break_call})
      fail_call(connected)
      account.expire
      refuse_renewals
      @now = 1.0

      assert_equal([needed, [needed, []]], [greet(connected), state_of(connected)])
    end

    it "keeps the other tools when a call needs more scopes, and never asks for them" do
      _server, connected = connect_with_token
      account.scope = "greet"

      assert_equal([needed, [nil, %w[greet wait]], 0], [greet(connected), state_of(connected), account.renewals.size])
    end

    it "needs a sign-in when the server wants more scopes after a renewal" do
      _server, connected = connect_with_token
      account.expire
      account.scope = "greet"

      assert_equal(needed, greet(connected))
    end

    it "is an ordinary failure when the server forbids a call for another reason" do
      _server, connected = connect_with_token(answers: {"tools/call" => status(403)})

      assert_match(/failed during the call.* status 403/, greet(connected))
    end

    it "pauses when the sign-in server can't be asked, and says that the call was not sent" do
      _server, connected = connect_with_token
      account.expire
      account.answer = -> { [503, {}, []] }

      assert_equal(
        [
          "MCP server \"calendar\" could not be reached, so the call was not sent: its sign-in could not be " \
            "renewed: Token endpoint returned status 503.",
          "MCP server \"calendar\" is down. The next try is possible in 1 seconds."
        ],
        Array.new(2) { greet(connected) }
      )
    end

    it "says why at the start when the sign-in server can't be asked" do
      account.expire
      account.answer = -> { [503, {}, []] }

      assert_match(/its tools are missing: its sign-in could not be renewed/, connect_with_token.last.listing.problem)
    end

    it "puts [secret] in place of the tokens, the old ones and the renewed ones" do
      old = [account.access, account.refresh]
      repeat = lambda do |request|
        McpTestServer.json_rpc(request, error: {code: 1, message: [*old, account.access, account.refresh].join(" ")})
      end

      _server, connected = connect_with_token(answers: {"tools/call" => repeat})
      account.expire

      assert_equal("[secret] [secret] [secret] [secret]", greet(connected))
    end

    it "puts [secret] in place of a token that the sign-in server repeats" do
      _server, connected = connect_with_token
      account.expire
      body = JSON.generate(error: "server_error", error_description: "no #{account.refresh}")
      account.answer = -> { [500, {}, [body]] }

      assert_match(/server_error: no \[secret\]\z/, greet(connected))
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
        ["Hello", %w[tools/call server/discover initialize notifications/initialized tools/list tools/call]],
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
        [nil, 1, %w[tools/list tools/call]],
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

    it "reads the tool list again when it reconnects" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      running <<
        McpTestServer.modern(port: server.port) do |mcp|
          define_tools(mcp)
          mcp.define_tool(name: "wave", description: "Waves", input_schema: {type: "object"}) { nil }
        end

      @now = 1.0
      greet(connected)

      assert_equal(%w[greet wait wave], tool_names(connected))
    end

    it "keeps the tools of a server that goes down" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      @now = 1.0
      greet(connected)

      assert_equal([%w[greet wait], nil], [tool_names(connected), connected.listing.problem])
    end

    it "still sends the arguments that a tool wants as headers after it reconnects" do
      schema = {type: "object", properties: {city: {type: "string", "x-mcp-header": "City"}}}
      list = -> (r) { McpTestServer.json_rpc(r, result: {tools: [{name: "forecast", inputSchema: schema}]}) }
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      restarted = run_server(port: server.port, answers: {"tools/list" => list})
      @now = 1.0
      connected.call_tool("forecast", {city: "Bern"}) { false }

      assert_equal("Bern", restarted.requests.last.headers["mcp-param-city"])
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

    it "runs two calls at the same time" do
      connected = connect(run_server(:legacy))
      running_calls = Array.new(2) { start_wait(connected) }
      events.close

      assert_equal(%w[waited waited], running_calls.map(&:value))
    end

    it "gives a running call its result when another call fails and a third one reconnects" do
      server = run_server(:legacy, answers: {"tools/call" => break_call})
      connected = connect(server)
      running_call = start_wait(connected)
      fail_call(connected)
      @now = 1.0
      third = greet(connected)
      events.close

      assert_equal(%w[Hello waited], [third, running_call.value])
    end

    it "ends the old session once its last call is over" do
      server = run_server(:legacy, answers: {"tools/call" => break_call})
      connected = connect(server)
      running_call = start_wait(connected)
      fail_call(connected)
      @now = 1.0
      greet(connected)
      before = methods_seen(server).count("DELETE")
      events.close
      running_call.join
      wait_until { methods_seen(server).include?("DELETE") }

      assert_equal([0, "Hello"], [before, greet(connected)])
    end

    it "reconnects once for two calls that find the server disconnected" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      restarted = run_server(port: server.port, answers: {"server/discover" => after_seconds(0.3)})
      @now = 1.0
      texts = Array.new(2) { in_thread(connected, "greet") }.map(&:value)

      assert_equal([%w[Hello Hello], 1], [texts, methods_seen(restarted).count("server/discover")])
    end

    it "reconnects once for two calls whose session expired" do
      server = run_server(:legacy)
      connected = connect(server)
      kill(server)
      expire = hold_until_both_arrive(404)
      expired = -> (request) { expire.call(request) if request.headers["mcp-session-id"] == @old_session }
      @old_session = server.requests.last.headers["mcp-session-id"]
      restarted = run_server(:legacy, port: server.port, answers: {"tools/call" => expired})
      texts = Array.new(2) { in_thread(connected, "greet") }.map(&:value)

      assert_equal([%w[Hello Hello], 1], [texts, methods_seen(restarted).count("initialize")])
    end

    it "keeps reconnecting for a call when another one that waits for it is stopped" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      restarted = run_server(port: server.port, answers: {"server/discover" => after_seconds(0.3)})
      @now = 1.0
      seen = -> { methods_seen(restarted).include?("server/discover") }
      stopped = Thread.new { connected.call_tool("greet", {}, &seen) }
      wait_until(&seen)

      assert_equal(
        ["Hello", nil, 1],
        [greet(connected), stopped.value, methods_seen(restarted).count("server/discover")]
      )
    end

    it "pauses once when two calls fail together" do
      connected = connect(run_server(answers: {"tools/call" => hold_until_both_arrive(500)}))
      Array.new(2) { in_thread(connected, "greet") }.each(&:join)

      assert_match(/in 1 seconds/, greet(connected))
    end

    it "starts no pause when a call fails on the old connection" do
      release = Queue.new
      fail_late = lambda do |request|
        next unless request.body.dig("params", "name") == "late"

        events << :started
        release.pop
        [500, {}, []]
      end

      either = -> (request) { break_call.call(request) || fail_late.call(request) }
      connected = connect(run_server(answers: {"tools/call" => either}))
      late = in_thread(connected, "late")
      events.pop
      fail_call(connected)
      @now = 1.0
      greet(connected)
      release << true

      assert_equal([true, "Hello"], [late.value.include?("failed during the call"), greet(connected)])
    end

    it "does not shorten the next pause when a call succeeds on the old connection" do
      connected = connect(run_server(answers: {"tools/call" => break_call}))
      running_call = start_wait(connected)
      fail_call(connected)
      events.close
      running_call.join
      @now = 1.0
      fail_call(connected)

      assert_match(/in 2 seconds/, greet(connected))
    end
  end

  describe "#read_tools_again" do
    def listing(*names)
      lambda { |r|
        McpTestServer.json_rpc(r, result: {tools: names.map { |name| {name:, inputSchema: {type: "object"}} }})
      }
    end

    def server_that_answers(first, second)
      answers = [first]
      run_server(answers: {"tools/list" => -> (request) { (answers.shift || second).call(request) }})
    end

    it "leaves a server alone that never connected" do
      server = run_server(answers: {"tools/list" => status(500)})
      connected = connect(server)
      sent = server.requests.length
      connected.read_tools_again

      assert_equal(sent, server.requests.length)
    end

    it "leaves a server alone that is in a pause" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      restarted = run_server(port: server.port)
      connected.read_tools_again

      assert_empty(restarted.requests)
    end

    it "takes the new list" do
      connected = connect(server_that_answers(listing("greet"), listing("greet", "wave")))
      before = tool_names(connected)
      connected.read_tools_again

      assert_equal([%w[greet], %w[greet wave]], [before, tool_names(connected)])
    end

    it "keeps the old list and starts a pause when it fails" do
      connected = connect(server_that_answers(listing("greet"), status(500)))
      connected.read_tools_again

      assert_equal(
        [%w[greet], nil, "MCP server \"calendar\" is down. The next try is possible in 1 seconds."],
        [tool_names(connected), connected.listing.problem, greet(connected)]
      )
    end

    it "gives up after the time for a call" do
      server = server_that_answers(listing("greet"), slow)
      connection = Lyre::Mcp::Connection.new(url: server.url, timeout: 0.2)
      connected = Lyre::Mcp::Server.connect_all({"calendar" => connection}, clock:).fetch(0)
      connected.read_tools_again

      assert_match(/is down/, greet(connected))
    end

    it "reads the list in a new session when the old one expired" do
      server = run_server(:legacy)
      connected = connect(server)
      kill(server)
      restarted = McpTestServer.legacy(port: server.port) do |mcp|
        mcp.define_tool(name: "wave", description: "Waves", input_schema: {type: "object"}) { nil }
      end

      running << restarted
      connected.read_tools_again

      assert_equal([%w[wave], 1], [tool_names(connected), methods_seen(restarted).count("initialize")])
    end

    it "keeps the old list when no new session can be opened" do
      server = run_server(:legacy)
      connected = connect(server)
      kill(server)
      run_server(:legacy, port: server.port, answers: {"initialize" => status(500)})
      connected.read_tools_again

      assert_equal([%w[greet wait], nil], [tool_names(connected), connected.listing.problem])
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

    it "ends the session that a running call still uses after a reconnect" do
      server = run_server(:legacy, answers: {"tools/call" => break_call})
      connected = connect(server)
      start_wait(connected)
      fail_call(connected)
      @now = 1.0
      greet(connected)
      connected.close

      assert_equal(2, methods_seen(server).count("DELETE"))
    end

    it "stops trying to connect a server that was down" do
      server = run_server
      kill(server)
      connected, pause = connect_when_told_to(server)
      pause.call
      connected.close
      restarted = run_server(port: server.port)
      go_on << true
      sleep(0.2)

      assert_empty(restarted.requests)
    end

    it "stops reconnecting" do
      server = run_server
      connected = connect(server)
      kill(server)
      greet(connected)
      release = Queue.new
      refuse = lambda do |_request|
        release.pop
        [500, {}, []]
      end

      restarted = run_server(port: server.port, answers: {"server/discover" => refuse})
      @now = 1.0
      connected.call_tool("greet", {}) { restarted.requests.any? }
      connected.close
      release << true
      sleep(0.2)

      assert_equal(["server/discover"], methods_seen(restarted))
    end
  end
end
