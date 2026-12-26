# frozen_string_literal: true

module Lyre::Reminders::Words
  extend self

  def line(reminder, now)
    prompt = reminder.prompt
    "#{time(reminder, now)}: #{prompt ? "I will do this: #{prompt}" : reminder.text}"
  end

  private

  def time(reminder, now)
    at = reminder.at
    return Lyre::Reminders::Moment.show(at, now) if at

    cron = reminder.cron.to_s
    upcoming = Lyre::Schedule.next_time(cron, nil, after: now) || now
    "Again and again (#{cron}), next on #{Lyre::Reminders::Moment.show(upcoming, now)}"
  end
end
