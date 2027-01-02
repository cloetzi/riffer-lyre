# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"

describe Lyre::Daemon::TurnLog do
  let(:out) { StringIO.new }

  def line_for(*messages, stop_reason: :completed, approvals: {})
    model = Lyre::Config::Model.new(role: "review", name: "local/big", reasoning: nil)
    log = Lyre::Daemon::TurnLog.new(out, profile: "example", fingerprint: "3f1c", channel: "matrix", model:)
    log.write(messages, stop_reason, 1.23456, approvals)
    JSON.parse(out.string, symbolize_names: true)
  end

  def assistant(input_tokens, output_tokens)
    usage = Riffer::Providers::TokenUsage.new(input_tokens:, output_tokens:)
    Riffer::Messages::Assistant.new("Secret plans", token_usage: usage)
  end

  def tool(name, **) = Riffer::Messages::Tool.new("Secret result", tool_call_id: "1", name:, **)

  describe "#write" do
    it "writes null for tokens that the provider did not report" do
      assert_equal([1, nil], line_for(Riffer::Messages::Assistant.new("Hello")).values_at(:steps, :tokens))
    end

    it "leaves out a tool name that the model made up, because it can hold a message's text" do
      made_up = tool("my_secret_plan", error: "Unknown tool", error_type: :unknown_tool)

      assert_equal(["clock"], line_for(tool("clock", error: "late", error_type: :timeout_error), made_up).fetch(:tools))
    end

    it "writes one line about the turn without the text of its messages" do
      messages = [Riffer::Messages::User.new("Secret"), assistant(10, 2), tool("clock"), assistant(20, 3)]

      assert_equal(
        [
          {
            profile: "example",
            fingerprint: "3f1c",
            channel: "matrix",
            role: "review",
            model: "local/big",
            steps: 2,
            tools: ["clock"],
            approvals: {allowed: ["clock"]},
            tokens: {input_tokens: 30, output_tokens: 5},
            seconds: 1.235,
            stop_reason: "completed"
          },
          1
        ],
        [line_for(*messages, approvals: {allowed: ["clock"]}), out.string.lines.size]
      )
    end
  end
end
