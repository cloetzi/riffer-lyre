# frozen_string_literal: true

module OwnerPrompt
  def self.build(text, ref: text, said: nil, source: "owner") = Lyre::Prompt.new(text:, source:, ref:, said:)
end
