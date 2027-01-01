# frozen_string_literal: true

module Lyre::Forgetting::Tool
  extend self

  NAME = "forget"
  DESCRIPTION = <<~TEXT
    Deletes words for good, from everything you noted and from all saved conversations. Use it only when the owner asks
    you to forget or delete something. Every message, noted fact and note that has the words is deleted whole. Give the
    name, the number or the few words that make it what it is, such as "Rex" for the name of a dog, and never a whole
    sentence, because the same thing was also said in other sentences. The owner is asked first, and nothing is deleted
    before they answer "yes". When a noted fact is only out of date, change it instead.
  TEXT

  def build(episode, forgetting)
    tool = Class.new(Riffer::Tool)
    tool.identifier(NAME)
    tool.description(DESCRIPTION)
    tool.params do
      required(
        :words,
        :array,
        of: :string,
        description: "The words to look for, as they were written. Give each other spelling as an entry of its own."
      )
    end

    tool.define_method(:call) do |words:, **|
      # @type var words: Array[String]
      Lyre::Forgetting::Tool.call(episode, forgetting, words)
    end

    tool
  end

  def call(episode, forgetting, words)
    result = forgetting.propose(words)
    case result
    when Lyre::Forgetting::Refused
      Riffer::Tools::Response.error("Nothing was deleted, because #{result.reason}.")
    else
      episode.ask.call(result.text, -> { forgetting.delete(result) })
      Riffer::Tools::Response.text(
        "Nothing is deleted yet. The owner sees this question now, and only their next message can answer it: " \
          "#{result.text}\nDon't answer it yourself. Tell them that you wait for their answer."
      )
    end
  end
end
