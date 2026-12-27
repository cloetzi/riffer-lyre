# frozen_string_literal: true

require "test_helper"
require "support/mcp_test_server"

describe Lyre::Mcp::Tool do
  let(:events) { Queue.new }
  let(:cancel_flag) { Riffer::Rig::Runtime::CancelFlag.new }
  let(:context) { Riffer::Agent::Context.new({cancel_flag:}) }

  def define_tools(mcp)
    schema = {type: "object", properties: {name: {type: "string"}}, required: %w[name]}
    mcp.define_tool(name: "say.hello", description: "Greets", input_schema: schema) do |name:|
      MCP::Tool::Response.new([{type: "text", text: "Hello #{name}"}])
    end

    mcp.define_tool(name: "bare", description: " ", input_schema: {type: "object"}) { raise "never called" }
    McpTestServer.define_wait(mcp, events)
  end

  def with_tool(name, era: :modern, timeout: 5, max_result: 100)
    server = McpTestServer.public_send(era) { |mcp| define_tools(mcp) }
    connection = Lyre::Mcp::Connection.new(url: server.url, timeout: 5)
    connection.connect
    definition = connection.tools.find { |tool| tool.name == name }
    yield(Lyre::Mcp::Tool.build("test__tool", name, connection, definition, timeout:, max_result:))
  ensure
    events.close
    connection&.close
    server.stop
  end

  describe ".identifier" do
    it "joins the names of the server and the tool, with other characters replaced" do
      assert_equal("my_server__say_hello", Lyre::Mcp::Tool.identifier("my server", "say.hello"))
    end
  end

  describe ".build" do
    it "gives the tool its identifier" do
      with_tool("say.hello") { |tool| assert_equal("test__tool", tool.identifier) }
    end

    it "takes the description and the input schema from the server" do
      with_tool("say.hello") do |tool|
        assert_equal(["Greets", %w[name]], [tool.description, tool.parameters_schema(strict: true)["required"]])
      end
    end

    it "doesn't call the server's schema strict, because an endpoint refuses a strict one that allows other fields" do
      with_tool("say.hello") { |tool| refute_predicate(tool, :strict_schema?) }
    end

    it "describes a tool without a description by its name" do
      with_tool("bare") { |tool| assert_equal("bare", tool.description) }
    end

    ["a string", {key: "an object"}, nil].each do |argument|
      it "refuses to call the server when the model replaces the context with #{argument.inspect}" do
        with_tool("wait") do |tool|
          call = Riffer::Messages::Assistant::ToolCall.new(
            call_id: "1",
            name: tool.identifier,
            arguments: JSON.generate(context: argument)
          )
          _call, response = Riffer::Tools::Runtime::Inline.new.execute([call], tools: [tool], context:).first

          assert_equal([Lyre::Mcp::Tool::CONTEXT_REFUSAL, true], [response.content, events.empty?])
        end
      end
    end

    it "answers with the result, cut to its limit" do
      with_tool("say.hello", max_result: 5) do |tool|
        response = tool.new.call_with_validation(context:, name: "Ada")

        assert_match(/\AHello\n\[Cut: these are the first 5 of 9 characters\./, response.content)
      end
    end

    %i[modern legacy].each do |era|
      it "stops the call on a #{era} server when its time is up" do
        with_tool("wait", era:, timeout: 0.3) do |tool|
          response = tool.new.call_with_validation(context:)
          seen_by_server = Array.new(2) { events.pop(timeout: 5) }

          assert_equal(%i[timeout_error started cancelled], [response.error_type, *seen_by_server])
        end
      end

      it "stops the call on a #{era} server when the turn is cancelled" do
        with_tool("wait", era:) do |tool|
          turn = Thread.new { tool.new.call_with_validation(context:) }
          started = events.pop(timeout: 5)
          cancel_flag.set

          assert_equal(%i[started cancelled cancelled], [started, turn.value.error_type, events.pop(timeout: 5)])
        end
      end
    end
  end
end
