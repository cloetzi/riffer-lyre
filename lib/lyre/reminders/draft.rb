# frozen_string_literal: true

module Lyre::Reminders::Draft
  extend self

  FORMS = "\"tomorrow 09:00\", \"friday 09:00\", \"2027-01-08 09:00\", \"20m\" for 20 minutes from now, " \
    "\"every day 07:00\", \"every sunday 19:00\", \"every other day 20:00\", \"every hour\", or a cron line"

  WEEK = "%G %V"
  NEXT = /\Anext (.+)/i

  def build(old, time:, what:, task:, now:)
    at, cron, problem = if time
      moment(time, now)
    else
      [old&.at, old&.cron, old ? nil : "\"when\" is needed; call this tool again with it"]
    end

    return [nil, problem] if problem

    what ||= old&.text || old&.prompt
    return [nil, "\"what\" is needed; call this tool again with it"] unless what

    task = !old&.prompt.nil? if task.nil?
    text, prompt = task ? [nil, what] : [what, nil]
    [Lyre::Reminders::Reminder.new(at:, cron:, text:, prompt:, about: (old&.about unless task)), nil]
  end

  private

  def moment(time, now)
    return [Lyre::Reminders::Moment.after(time, now), nil, nil] if Lyre::Schedule::DURATION.match?(time)

    cron = Lyre::Reminders::Repetition.spoken(time, now) || time
    return once(time, now) unless Lyre::Schedule::PLAIN_CRON.match?(cron)

    [nil, cron, Lyre::Reminders::Repetition.problem(cron)]
  end

  def coming(time, now)
    day = time[NEXT, 1]
    Lyre::Reminders::Moment.spoken(day, now) if day
  end

  def next_week(time, now)
    coming = coming(time, now)
    coming if coming && coming.strftime(WEEK) != now.getlocal.strftime(WEEK)
  end

  def two_days(time, now)
    coming = coming(time, now)
    return unless coming

    day = coming.strftime("%A")
    later = (coming.to_date + 7).strftime("%F #{coming.strftime("%R")}")
    "#{time.inspect} can mean two days. Do not ask, because the owner sees the date: call this tool again with " \
      "\"when\" #{coming.strftime("%F %R").inspect}, the coming #{day}, or with #{later.inspect} if " \
      "they clearly mean the one after"
  end

  def once(time, now)
    at = Lyre::Reminders::Moment.spoken(time, now) ||
      next_week(time, now) ||
      Lyre::Reminders::Moment.parse(time)&.getlocal
    unless at
      two_days = two_days(time, now)
      return [nil, nil, two_days] if two_days

      return [
        nil,
        nil,
        "\"when\" must be a time that exists, in one of these forms, always in English: #{FORMS}; " \
          "call this tool again with one of them"
      ]
    end

    over = "that time is over: it is #{Lyre::Reminders::Moment.dump(now.getlocal)} now" if at <= now
    [at, nil, over]
  end
end
