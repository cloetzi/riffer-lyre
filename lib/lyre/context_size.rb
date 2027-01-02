# frozen_string_literal: true

module Lyre::ContextSize
  extend self

  CHARACTERS_PER_TOKEN = 4
  PHOTO_TOKENS = 1_500

  def tokens(messages)
    reports = messages.filter_map { |message| message.token_usage if message.is_a?(Riffer::Messages::Assistant) }
    reports.last&.input_tokens || estimate(messages)
  end

  private

  def estimate(messages)
    photos = messages.sum { |message| message.is_a?(Riffer::Messages::User) ? message.files.size : 0 }
    (messages.sum { |message| characters(message) } / CHARACTERS_PER_TOKEN) + (photos * PHOTO_TOKENS)
  end

  def characters(message)
    calls = message.is_a?(Riffer::Messages::Assistant) ? message.tool_calls.sum { |call| call.arguments.to_s.size } : 0
    message.content.to_s.size + calls
  end
end
