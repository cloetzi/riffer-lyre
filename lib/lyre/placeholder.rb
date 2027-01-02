# frozen_string_literal: true

module Lyre::Placeholder
  TEXTS = {
    "photo" => "[photo]",
    "voice" => "[voice message]",
    "heard" => "[from a voice message]",
    "file" => "[file]"
  }.freeze

  def self.add(text, kinds)
    [text, *kinds.map { |kind| TEXTS.fetch(kind) }].reject { |part| part.strip.empty? }.join(" ")
  end

  def self.add_saved(text, message)
    add(text, message.fetch(:attachments, []).map { |attachment| attachment.fetch(:kind) })
  end
end
