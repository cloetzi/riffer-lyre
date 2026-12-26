# frozen_string_literal: true

require "date"

module Lyre::Reminders::Moment
  extend self

  WRITTEN = /\A(\d{4}-\d\d-\d\d)(?:[T ](\d\d:\d\d)(?: ?([+-]\d\d:\d\d))?)?\z/
  SPOKEN = /\A(today|tomorrow|#{Date::DAYNAMES.join("|")})(?:,? (?:at )?(\d\d?)(?::(\d\d))?)?\z/i
  MORNING = "09:00"
  FAR_SECONDS = 300 * 86_400

  def parse(text)
    match = WRITTEN.match(text)
    return unless match

    day, clock, offset = match.captures
    clock ||= MORNING
    time = Time.new("#{day} #{clock}:00 #{offset}".strip)
    time if time.strftime("%F %R") == "#{day} #{clock}"
  rescue ArgumentError
    nil
  end

  def spoken(text, now)
    day, hour, minute = SPOKEN.match(text.strip)&.captures
    return unless day

    clock = hour ? "#{hour.rjust(2, "0")}:#{minute.to_s.rjust(2, "0")}" : MORNING
    today = now.getlocal.to_date
    dates = case day.downcase
    when "today"
      [today]
    when "tomorrow"
      [today + 1]
    else
      (today..(today + 7)).select { |date| date.strftime("%A").casecmp?(day) }
    end

    times = dates.filter_map { |date| parse("#{date} #{clock}") }
    times.find { |time| time > now } || times.first
  end

  def after(duration, now)
    seconds = Lyre::Schedule.seconds(duration)
    Time.at(((now + seconds).to_r / 60).ceil * 60)
  end

  def dump(time) = time.strftime("%F %R %:z")

  def show(time, now)
    year = " %Y" if (time - now).abs > FAR_SECONDS
    time.strftime("%A, %-d %B#{year}, %R")
  end
end
