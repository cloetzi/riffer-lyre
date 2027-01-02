# frozen_string_literal: true

require "json"

module Lyre::Config::Report
  extend self

  VARIABLES_ENTRY = /
    \A(?:
      mcp\.servers\.[^.]+\.auth\.|
      (?:mcp\.servers\.[^.]+\.oauth\.client_secret|providers\.[^.]+\.key|channels\.[^.]+\.store_key|backup\.key)\z
    )
  /x

  def lines(written, env:, now:)
    leaves = Lyre::Config::Merge.leaves(written.settings).sort_by(&:first)
    rows = leaves.map { |key, value| row(key, value, written.sources.fetch(key), env) }
    job_rows = written.jobs.map { |job| job_row(job, written.sources, now) }

    align(rows + job_rows, ["fingerprint", written.fingerprint])
  end

  private

  def row(key, value, source, env)
    [key, JSON.generate(value), [source, *variable_note(key, value, env)].join("  ")]
  end

  def job_row(job, sources, now)
    key = "schedule.#{job.name}"
    next_run = Lyre::Schedule.next_run(job, after: now)
    note = next_run ? next_run.strftime("next %a %Y-%m-%d %H:%M %:z") : "this machine doesn't know #{job.timezone}"
    [key, JSON.generate(job.cron), "#{sources.fetch(key)}  #{note}"]
  end

  def variable_note(key, value, env)
    return [] unless key.match?(VARIABLES_ENTRY)

    variable = value.lazy.filter_map { |name| Lyre::Config::SecretFiles.source(name, env) }.first
    [variable ? "#{variable} is set" : "no variable is set"]
  end

  def align(rows, footer)
    label, text = footer
    key_width = [label, *rows.map { |key, _, _| key }].map(&:length).max.to_i
    value_width = rows.map { |_, value, _| value.length }.max.to_i
    aligned = rows.map { |key, value, origin| "#{key.ljust(key_width)}  #{value.ljust(value_width)}  #{origin}" }
    [*aligned, "#{label.ljust(key_width)}  #{text}"]
  end
end
