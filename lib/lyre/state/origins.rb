# frozen_string_literal: true

module Lyre::State::Origins
  extend self

  SOURCES = {"assistant" => "model", "tool" => "tool", "user" => "owner"}.freeze

  def add_to_session(lines)
    lines.map do |line|
      message = line[:message]
      next line if message.nil? || message.key?(:source)

      source = message[:context_update] ? "lyre" : SOURCES.fetch(message.fetch(:role), "lyre")
      {**line, message: {**message, source:}}
    end
  end

  def add_to_journal(lines)
    texts = lines
      .filter_map { |line| line.values_at(:id, :text) if line.fetch(:type) == "received" }
      .to_h
    lines.map do |line|
      next line unless line.fetch(:type) == "started"

      id, text = line.values_at(:id, :prompt)
      {**line, prompt: {text:, source: "owner", ref: (id if texts[id] == text), said: nil}}
    end
  end
end
