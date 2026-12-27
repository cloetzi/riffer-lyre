# frozen_string_literal: true

require "date"

module Lyre::Reminders::Repetition
  extend self

  MORNING_HOUR = 9
  HOURLY = "0 * * * *"
  DAYS = {
    "day" => "*",
    "weekday" => "1-5",
    **Date::DAYNAMES.map(&:downcase).each_with_index.to_h { |name, index| [name, index.to_s] }
  }.freeze
  OTHER_DAYS = %w[1%2,3%2,5%2,0%2,2%2+1,4%2+1,6%2+1 2%2,4%2,6%2,1%2+1,3%2+1,5%2+1,0%2+1].freeze
  OTHER = /\Aevery (?:other|second|2) days?,? ?(?:at )?(?:(\d\d?)(?::(\d\d))?)?\z/
  SPOKEN = /\Aevery (#{DAYS.keys.join("|")})(?:,? (?:at )?(\d\d?)(?::(\d\d))?)?\z/
  SHORTEST_MINUTES = 15
  MINUTES_PER_HOUR = 60
  HOURS_PER_DAY = 24
  CATCH_UP_SECONDS = 3600

  def spoken(text, now)
    words = text.strip.downcase
    return HOURLY if words == "every hour"

    other = OTHER.match(words)
    return every_other_day(other[1], other[2], now) if other

    match = SPOKEN.match(words)
    return unless match

    day, hour, minute = match.captures
    "#{minute.to_i} #{(hour || MORNING_HOUR).to_i} * * #{DAYS.fetch(day.to_s)}"
  end

  def problem(cron)
    unknown = Lyre::Schedule::CRON_CHECK.call(cron)
    return "\"when\" #{unknown}" if unknown

    parsed = Fugit::Cron.do_parse(cron)
    minutes = parsed.minutes || [*0...MINUTES_PER_HOUR]
    hours = parsed.hours || [*0...HOURS_PER_DAY]
    return unless gaps(minutes, hours).any? { |gap| gap < SHORTEST_MINUTES }
    "a reminder may not run more often than every 15 minutes"
  end

  def job(name, cron, prompt, channel)
    Lyre::Schedule::Job.new(
      name:,
      cron:,
      prompt:,
      channel:,
      timezone: nil,
      catch_up: CATCH_UP_SECONDS,
      quiet: true
    )
  end

  def words(cron)
    OTHER_DAYS.any? { |days| cron.end_with?(" #{days}") } ? "every other day" : cron
  end

  private

  def every_other_day(hour, minute, now)
    lines = OTHER_DAYS.map { |days| "#{minute.to_i} #{(hour || MORNING_HOUR).to_i} * * #{days}" }
    lines.min_by { |line| Lyre::Schedule.next_time(line, nil, after: now) || now }
  end

  def gaps(minutes, hours)
    hours_in_a_row = hours.any? { |hour| hours.include?((hour + 1) % HOURS_PER_DAY) }
    minutes += [minutes.first.to_i + MINUTES_PER_HOUR] if hours_in_a_row
    minutes.each_cons(2).map { |pair| pair.last.to_i - pair.first.to_i }
  end
end
