# frozen_string_literal: true

module Reminders
  def self.build(at: nil, cron: nil, text: nil, prompt: nil, about: nil)
    Lyre::Reminders::Reminder.new(at:, cron:, text:, prompt:, about:)
  end
end
