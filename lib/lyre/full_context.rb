# frozen_string_literal: true

module Lyre::FullContext
  PHRASES = Regexp.union(
    "prompt is too long",
    "input is too long",
    "context window",
    "context length",
    "context_length",
    "context size",
    "exceeds the maximum number of tokens"
  )

  def self.reported_by?(error)
    Riffer::Rig::Runtime::ErrorMessage.of(error).downcase.match?(PHRASES)
  end
end
