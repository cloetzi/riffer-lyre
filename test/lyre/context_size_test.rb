# frozen_string_literal: true

require "test_helper"

describe Lyre::ContextSize do
  describe ".tokens" do
    def answer(text, input_tokens: nil, **)
      token_usage = Riffer::Providers::TokenUsage.new(input_tokens:, output_tokens: 1) if input_tokens
      Riffer::Messages::Assistant.new(text, token_usage:, **)
    end

    it "is what the provider reported for the last request" do
      messages = [answer("One", input_tokens: 50), Riffer::Messages::User.new("Two"), answer("Two", input_tokens: 70)]

      assert_equal(70, Lyre::ContextSize.tokens(messages))
    end

    it "counts a token for every four characters without a report, also those of the tool calls" do
      call = Riffer::Messages::Assistant::ToolCall.new(call_id: "1", name: "add", arguments: "a" * 40)
      messages = [Riffer::Messages::User.new("b" * 400), answer("", tool_calls: [call]), answer("c" * 4)]

      assert_equal(111, Lyre::ContextSize.tokens(messages))
    end
  end
end
