# frozen_string_literal: true

module Lyre::Placeholder
  TEXTS = {
    "photo" => "[photo]",
    "voice" => "[voice message]",
    "heard" => "[from a voice message]",
    "file" => "[file]"
  }.freeze
  NAMED = "[file %s]"

  def self.add(text, attachments) = add_saved(text, {attachments: attachments.map(&:to_h)})

  def self.add_file(text, filename) = add_saved(text, {attachments: [{kind: "file", filename:}]})

  def self.add_saved(text, message)
    words = message.fetch(:attachments, []).map do |attachment|
      filename = attachment[:filename]
      filename ? format(NAMED, filename) : TEXTS.fetch(attachment.fetch(:kind))
    end

    [text, *words].reject { |part| part.strip.empty? }.join(" ")
  end
end
