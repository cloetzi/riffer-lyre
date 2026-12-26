# frozen_string_literal: true

require "json"
require "psych"

module Lyre::Reminders::Format
  extend self

  TIMES = %w[at cron].freeze
  CONTENTS = %w[text prompt].freeze

  def dump(reminder)
    at = reminder.at
    written = {
      at: at && Lyre::Reminders::Moment.dump(at),
      cron: reminder.cron,
      text: reminder.text,
      prompt: reminder.prompt
    }.compact
    "- #{written.map { |key, value| "#{key}: #{JSON.generate(value)}" }.join("\n  ")}"
  end

  def load(entry)
    written = Psych.safe_load(entry)
    fields = written.first if written.is_a?(Array) && written.one?
    return unless fields.is_a?(Hash) && fields.values.all?(String)
    return unless [TIMES, CONTENTS].all? { |keys| (fields.keys & keys).one? } && fields.size == 2

    at, cron, text, prompt = fields.values_at(*TIMES, *CONTENTS)
    return if cron && Lyre::Reminders::Repetition.problem(cron)

    time = Lyre::Reminders::Moment.parse(at) if at
    Lyre::Reminders::Reminder.new(at: time, cron:, text:, prompt:) if time || cron
  rescue Psych::Exception
    nil
  end
end
