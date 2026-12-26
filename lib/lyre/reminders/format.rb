# frozen_string_literal: true

require "json"
require "psych"

module Lyre::Reminders::Format
  extend self

  TIMES = %w[at cron].freeze
  CONTENTS = %w[text prompt].freeze
  ABOUT = "about"

  def dump(reminder)
    at = reminder.at
    written = {
      at: at && Lyre::Reminders::Moment.dump(at),
      cron: reminder.cron,
      text: reminder.text,
      prompt: reminder.prompt,
      about: reminder.about
    }.compact
    "- #{written.map { |key, value| "#{key}: #{JSON.generate(value)}" }.join("\n  ")}"
  end

  def load(entry)
    written = Psych.safe_load(entry)
    fields = written.first if written.is_a?(Array) && written.one?
    return unless fields.is_a?(Hash) && fields.values.all?(String)
    return unless [TIMES, CONTENTS].all? { |keys| (fields.keys & keys).one? }

    at, cron, text, prompt, about = fields.values_at(*TIMES, *CONTENTS, ABOUT)
    return if fields.compact.size > (about && text ? 3 : 2)
    return if cron && Lyre::Reminders::Repetition.problem(cron)

    time = Lyre::Reminders::Moment.parse(at) if at
    Lyre::Reminders::Reminder.new(at: time, cron:, text:, prompt:, about:) if time || cron
  rescue Psych::Exception
    nil
  end
end
