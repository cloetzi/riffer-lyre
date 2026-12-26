# frozen_string_literal: true

module Lyre::ContextSize
  extend self

  CHARACTERS_PER_TOKEN = 4

  def tokens(messages)
    reports = messages.filter_map { |message| message.token_usage if message.is_a?(Riffer::Messages::Assistant) }
    reports.last&.input_tokens || (messages.sum { |message| characters(message) } / CHARACTERS_PER_TOKEN)
  end

  private

  def characters(message)
    calls = message.is_a?(Riffer::Messages::Assistant) ? message.tool_calls.sum { |call| call.arguments.to_s.size } : 0
    message.content.to_s.size + calls
  end
end
