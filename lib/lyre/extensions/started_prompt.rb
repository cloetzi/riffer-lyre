# frozen_string_literal: true

module Lyre::Extensions::StartedPrompt
  def self.section(name, messages)
    head = messages.first
    return unless head.is_a?(Riffer::Messages::System)

    Riffer::Rig::Runtime::SystemPrompt.sections(head.content).fetch(name, "")
  end
end
