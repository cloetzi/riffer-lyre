# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/mcp_test_server"
require "support/recorded_output"

describe Lyre::Conversation do
  let(:folder) { ConversationFolder.new }
  let(:output) { RecordedOutput.new }
  let(:rebuilds) { [] }
  let(:running) { [] }
  let(:greeting) { {name: "server__greet", arguments: {}} }

  after do
    running.each(&:stop)
    ScriptedProvider.unregister
    folder.remove
  end

  def turn(conversation, text, stopped: -> { false }) = conversation.turn(text, output, stopped:)

  def contents(call) = ConversationFolder.texts(call.fetch(:messages).drop(1))

  def run_server(*tool_names, port: 0)
    server = McpTestServer.legacy(port:) do |mcp|
      tool_names.each do |name|
        mcp.define_tool(name:, description: "Greets", input_schema: {type: "object"}) do
          MCP::Tool::Response.new([{type: "text", text: "Hello from #{name}"}])
        end
      end
    end

    running << server
    server
  end

  def kill(server) = running.delete(server).stop

  def open_with_server(server, allow: ["*"])
    served = ConversationFolder.new(mcp_url: server.url, allow:)
    served.open_agent do |agent|
      counted = count_rebuilds(agent)
      yield(served.conversation(counted), counted)
    end

  ensure
    served&.remove
  end

  def count_rebuilds(agent)
    counted = SimpleDelegator.new(agent)
    seen = rebuilds
    counted.define_singleton_method(:rebuild_runtime) do |runtime, mcp:|
      seen << mcp.definitions.keys
      super(runtime, mcp:)
    end

    counted
  end

  def offer(definitions: {}, down: {}, left_out: [])
    extension = Riffer::Rig.extension("mcp") { nil }
    Lyre::Extensions::Mcp::Offer.new(extension:, definitions:, down:, left_out:)
  end

  def turns_with(*offers)
    ScriptedProvider.answer_with(*Array.new(offers.length) { {content: "Hello."} })
    folder.open_agent do |agent|
      offering = count_rebuilds(agent)
      offering.define_singleton_method(:mcp) { offers.shift }
      conversation = folder.conversation(offering)
      offers.length.times do
        yield(conversation) if block_given?
        turn(conversation, "Hello?")
      end
    end

    output.rest
  end

  def tools_offered(provider) = provider.calls.map { |call| call.fetch(:tools).map(&:name) }

  describe "#turn" do
    it "saves the message and the answer" do
      ScriptedProvider.answer_with({content: "It is noon."})
      folder.open { |conversation| turn(conversation, "What time is it?") }

      assert_equal(["What time is it?", "It is noon."], folder.said)
    end

    it "continues the saved conversation" do
      ScriptedProvider.answer_with({content: "It is noon."})
      folder.open { |conversation| turn(conversation, "What time is it?") }
      provider = ScriptedProvider.answer_with({content: "Yes."})
      folder.open { |conversation| turn(conversation, "Sure?") }

      assert_equal(["What time is it?", "It is noon.", "Sure?"], contents(provider.calls.first))
    end

    it "cancels a turn that was stopped before it began, after saving the message" do
      ScriptedProvider.answer_with({content: "It is noon."})
      reason = folder.open { |conversation| turn(conversation, "What time is it?", stopped: -> { true }) }

      assert_equal([:cancelled, "What time is it?"], [reason, folder.said.first])
    end
  end

  describe "#turn with a callback" do
    def reports_of
      now = 0
      output.define_singleton_method(:end_text) do
        now += 2.5
        super()
      end

      reports = []
      on_turn = lambda do |messages, reason, seconds|
        said = messages.grep_v(Riffer::Messages::System).map { |message| message.content.strip }
        reports << [said, reason, seconds]
      end

      folder.open_agent do |agent|
        clock = -> { Time.at(now) }
        yield(Lyre::Conversation.new(id: "room", agent:, sessions: folder.sessions, clock:, on_turn:))
      end

      reports
    end

    it "reports a turn that failed" do
      ScriptedProvider.fail_after("", Riffer::Error.new("overloaded"))
      reports = reports_of do |conversation|
        turn(conversation, "Hello?")
      rescue Riffer::Error
        nil
      end

      assert_equal([[["Hello?"], :failed, 2.5]], reports)
    end

    it "reports the messages, the stop reason and the seconds of each turn" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      reports = reports_of { |conversation| %w[First Second].each { |text| turn(conversation, text) } }

      assert_equal([[%w[First One.], :completed, 2.5], [%w[Second Two.], :completed, 2.5]], reports)
    end
  end

  describe "#turn with MCP servers" do
    it "calls the tool of a server that was down when the conversation began" do
      server = run_server("greet")
      kill(server)
      provider = ScriptedProvider.answer_with({content: "No."}, {tool_calls: [greeting]}, {content: "Yes."})
      open_with_server(server) do |conversation, agent|
        turn(conversation, "Can you greet?")
        run_server("greet", port: server.port)
        Timeout.timeout(10) { sleep(0.01) until agent.mcp.down.empty? }
        turn(conversation, "And now?")
      end

      assert_equal(
        [[[], ["server__greet"], ["server__greet"]], ["Can you greet?", "No.", "And now?", "", "Hello from greet"]],
        [tools_offered(provider), contents(provider.calls.last)]
      )
    end

    it "offers no tool that a server adds without a rule, and does not rebuild" do
      server = run_server("greet")
      provider = ScriptedProvider.answer_with({tool_calls: [greeting]}, {content: "Hello."})
      listed = open_with_server(server, allow: ["greet"]) do |conversation|
        kill(server)
        restarted = run_server("greet", "delete", port: server.port)
        2.times { turn(conversation, "Greet me.") }
        restarted.requests.count { |request| request.body&.fetch("method") == "tools/list" }
      end

      assert_equal([1, [["server__greet"]], []], [listed, tools_offered(provider).uniq, rebuilds])
    end

    it "does not rebuild when the tools are the same" do
      turns_with(*Array.new(2) { offer(definitions: {"a" => ["Reads", {"type" => "object"}]}) })

      assert_empty(rebuilds)
    end

    it "rebuilds once when the tools change" do
      changed = Array.new(2) { offer(definitions: {"b" => ["Reads", {}]}) }
      turns_with(offer(definitions: {"a" => ["Reads", {}]}), *changed)

      assert_equal([["b"]], rebuilds)
    end

    it "takes the current tools without a rebuild when the runtime was closed" do
      turns_with(offer, offer(definitions: {"a" => ["Reads", {}]}), &:close)

      assert_empty(rebuilds)
    end

    it "tells once, before the answer, which tools are missing and once that they are back" do
      missing = offer(down: {"notes" => "It is down."}, left_out: ["A tool was left out."])
      lines = turns_with(missing, missing, offer, offer)
      back = [:notice, "MCP server \"notes\" is connected now, so its tools are back."]

      assert_equal(
        [
          [:notice, "It is down."],
          [:notice, "A tool was left out."],
          [:text, "Hello."],
          [:text, "Hello."],
          back,
          [:text, "Hello."],
          [:text, "Hello."]
        ],
        lines
      )
    end
  end

  describe "#cancel" do
    it "does nothing before the first turn" do
      ScriptedProvider.answer_with({content: "Hello."})

      assert_nil(folder.open(&:cancel))
    end
  end

  describe "#close" do
    it "lets the next turn continue the conversation" do
      provider = ScriptedProvider.answer_with({content: "It is noon."}, {content: "Yes."})
      open = folder.open do |conversation|
        turn(conversation, "What time is it?")
        conversation.close
        [conversation.open?, turn(conversation, "Sure?"), conversation.open?]
      end

      assert_equal(
        [[false, :completed, true], ["What time is it?", "It is noon.", "Sure?"]],
        [open, contents(provider.calls.last)]
      )
    end
  end
end
