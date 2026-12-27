# frozen_string_literal: true

module Lyre::Review::NoteTool
  NAME = "write_note"
  MAX_CHARS = 1500
  SAVED = "The note is saved. Go on with the facts. When there is nothing to save, answer \"Done.\""
  DESCRIPTION = "Keeps your note about this conversation, and replaces the one before. " \
    "The next conversation starts with it."

  def self.build(draft)
    tool = Class.new(Riffer::Tool)
    tool.identifier(NAME)
    tool.description(DESCRIPTION)
    tool.params do
      required(
        :text,
        :string,
        description: "What it was about, what was decided and what is still open, in at most #{MAX_CHARS} characters"
      )
    end

    tool.define_method(:call) do |text:, **|
      # @type var text: String
      Lyre::Review::NoteTool.call(draft, text.strip)
    end

    tool
  end

  def self.call(draft, text)
    return Riffer::Tools::Response.error("The note is empty.") if text.empty?

    if text.length > MAX_CHARS
      return Riffer::Tools::Response.error(
        "The note has #{text.length} characters, and may have #{MAX_CHARS}. Shorten it."
      )
    end

    draft.write_note(text)
    Riffer::Tools::Response.text(SAVED)
  end
end
