# frozen_string_literal: true

require "fugit"
require "psych"

module Lyre::Schedule
  extend self

  Job = Data.define(:name, :cron, :prompt, :channel, :timezone, :catch_up, :quiet)
  Loaded = Data.define(:jobs, :contents)

  EMPTY = Loaded.new(jobs: [], contents: {})
  DURATION = /\A(\d+)([mhd])\z/
  UNIT_SECONDS = {"m" => 60, "h" => 3600, "d" => 86_400}.freeze
  PLAIN_CRON = %r{\A[\w*/,-]+(?: +[\w*/,-]+){3} +[\w*/,%+-]+\z}
  DEFAULT_CATCH_UP = "1h"
  REQUIRED = %w[name cron prompt channel].freeze

  NAME_CHECK = lambda do |value|
    value.is_a?(String) ? Lyre::Config::Schema::SERVER_NAME_CHECK.call(value) : "must be a string"
  end

  CRON_CHECK = lambda do |value|
    known = value.is_a?(String) && PLAIN_CRON.match?(value) && Fugit::Cron.parse(value)
    known ? nil : "must be a cron line with five fields, such as \"30 7 * * *\""
  end

  TEXT_CHECK = -> (value) { value.is_a?(String) && !value.strip.empty? ? nil : "must be a text that is not empty" }

  DURATION_CHECK = lambda do |value|
    known = value.is_a?(String) && DURATION.match?(value)
    known ? nil : "must be a number of minutes, hours or days, such as \"30m\", \"2h\" or \"1d\""
  end

  CHECKS = {
    "name" => NAME_CHECK,
    "cron" => CRON_CHECK,
    "prompt" => TEXT_CHECK,
    "channel" => TEXT_CHECK,
    "timezone" => Lyre::Config::Schema::TIME_ZONE_CHECK,
    "catch_up" => DURATION_CHECK,
    "quiet" => Lyre::Config::Schema::BOOLEAN_CHECK
  }.freeze

  def load(profile, channels:, timezone:)
    label = profile.schedule_label
    text, problems = Lyre::TextFile.read(profile.schedule_path, label, required: false)
    return [EMPTY, problems] unless text

    entries = Psych.safe_load(text) || []
    return [EMPTY, ["#{label}: must be a list of jobs"]] unless entries.is_a?(Array)

    problems = entries.each_with_index.flat_map { |entry, index| entry_problems(entry, index, channels) }
    problems += repeated_names(entries)
    return [EMPTY, problems.map { |problem| "#{label}: #{problem}" }] if problems.any?

    [Loaded.new(jobs: entries.map { |entry| job(entry, timezone) }, contents: {"schedule" => entries}), []]
  rescue Psych::SyntaxError => e
    [EMPTY, ["#{label}: invalid YAML in line #{e.line}: #{e.problem}"]]
  rescue Psych::BadAlias, Psych::DisallowedClass
    [EMPTY, ["#{label}: may hold only plain texts, numbers and lists; put a text that looks like a date in quotes"]]
  end

  def next_run(job, after:) = next_time(job.cron, job.timezone, after:)

  def next_time(cron, timezone, after:)
    parsed = Fugit::Cron.parse([cron, timezone].compact.join(" "))
    return unless parsed

    time = parsed.next_time(after).translate(timezone)
    Time.at(time.to_i, in: time.strftime("%:z"))
  end

  def due?(job, last_at:, now:)
    missed = next_run(job, after: [last_at, now - job.catch_up].max)
    !missed.nil? && missed <= now
  end

  def seconds(duration) = duration.to_i * UNIT_SECONDS.fetch(duration[-1])

  private

  def entry_problems(entry, index, channels)
    return ["job #{index + 1} must be a mapping with a \"name\""] unless entry.is_a?(Hash)

    name = entry["name"]
    title = name.is_a?(String) ? "job #{name.inspect}" : "job #{index + 1}"
    missing = (REQUIRED - entry.keys).map { |key| "has no \"#{key}\"" }
    (missing + key_problems(entry) + channel_problems(entry["channel"], channels)).map { |problem|
      "#{title} #{problem}"
    }
  end

  def key_problems(entry)
    entry.filter_map do |key, value|
      check = CHECKS.fetch(key, nil)
      next "has an unknown key #{key.inspect}" unless check

      problem = check.call(value)
      "#{key.inspect} #{problem}" if problem
    end
  end

  def channel_problems(channel, channels)
    return [] if TEXT_CHECK.call(channel) || channels.include?(channel)

    ["names the channel #{channel.inspect}, which is not under \"channels\" in the settings"]
  end

  def repeated_names(entries)
    names = entries.filter_map { |entry| entry["name"] if entry.is_a?(Hash) }
    names.tally.filter_map { |name, count| "more than one job is named #{name.inspect}" if count > 1 }
  end

  def job(entry, timezone)
    Job.new(
      name: entry.fetch("name"),
      cron: entry.fetch("cron"),
      prompt: entry.fetch("prompt"),
      channel: entry.fetch("channel"),
      timezone: entry.fetch("timezone", timezone),
      catch_up: seconds(entry.fetch("catch_up", DEFAULT_CATCH_UP)),
      quiet: entry.fetch("quiet", false)
    )
  end
end
