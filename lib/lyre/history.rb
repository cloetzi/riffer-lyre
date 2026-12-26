# frozen_string_literal: true

module Lyre::History
  extend self

  def last_said(entries, count)
    entries
      .filter_map { |entry| carried(entry) }
      .last(count)
      .drop_while { |entry| entry.message.fetch(:source) == "model" }
  end

  def split_last_turn(entries)
    reply = entries.reverse.take_while { |entry| source_of(entry) != "owner" }
    earlier = entries.take(entries.size - reply.size - 1)
    [earlier, entries.drop(earlier.size)]
  end

  def tools_ran?(entries)
    entries.any? { |entry| source_of(entry) == "tool" }
  end

  private

  def carried(entry)
    source = source_of(entry)
    return unless %w[owner model].include?(source)

    message = Riffer::Messages::Base.from_hash(entry.message)
    content = message.content
    return if content.strip.empty?

    Riffer::Rig::Stores::MessageEntry.new(
      message: {role: message.role.to_s, content:, source:, carried: true},
      recorded_at: entry.recorded_at
    )
  end

  def source_of(entry) = entry.message.fetch(:source)
end
