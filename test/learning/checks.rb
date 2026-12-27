# frozen_string_literal: true

require "time"

module Learning::Checks
  extend self

  def failure(check, result)
    return wrong_runs(check.fetch("runs"), result) if check.key?("runs")

    text = result.text(check.fetch("in"))
    text unless fits?(check, text)
  end

  private

  def fits?(check, text)
    has, lacks, in_order = check.values_at("has", "lacks", "in_order")
    (has.nil? || text.match?(pattern(has))) &&
      (lacks.nil? || !text.match?(pattern(lacks))) &&
      (in_order.nil? || text.match?(pattern(in_order.join(".*"), Regexp::MULTILINE)))
  end

  def pattern(words, options = 0) = Regexp.new(words, Regexp::IGNORECASE | options)

  def wrong_runs(expected, result)
    ranges = expected.map { |range| Range.new(*range.split(" to ").map { |time| Time.parse(time) }) }
    schedules = result.runs([ranges.size, 1].max)
    return if schedules.empty? && ranges.empty?
    return if schedules.one? && schedules.first.zip(ranges).all? { |time, range| range&.cover?(time) }

    schedules.empty? ? "no reminder" : schedules
      .map { |times|
        times
          .map { |time|
            time.strftime("%F %R")
          }
          .join(", ")
      }
      .join("; ")
  end
end
