# frozen_string_literal: true

require "json"

module Lyre::Config::Report
  extend self

  VARIABLES_ENTRY = /\A(?:mcp\.servers\.[^.]+\.auth\.|providers\.[^.]+\.key\z|channels\.[^.]+\.store_key\z)/

  def lines(written, env:)
    leaves = Lyre::Config::Merge.leaves(written.settings).sort_by(&:first)
    rows = leaves.map { |key, value| row(key, value, written.sources.fetch(key), env) }

    align(rows, ["fingerprint", written.fingerprint])
  end

  private

  def row(key, value, source, env)
    [key, JSON.generate(value), [source, *variable_note(key, value, env)].join("  ")]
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
