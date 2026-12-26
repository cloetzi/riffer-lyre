# frozen_string_literal: true

module SavedMessages
  def self.build(source, text, recorded_at = "2026-06-12T18:15:00.000Z", **saved)
    role = {"owner" => "user", "job" => "user", "model" => "assistant", "tool" => "tool"}.fetch(source)
    said = source == "owner" ? {said: text} : {}
    Riffer::Rig::Stores::MessageEntry.new(message: {role:, content: text, source:, **said, **saved}, recorded_at:)
  end
end
