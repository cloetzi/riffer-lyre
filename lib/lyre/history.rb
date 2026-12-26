# frozen_string_literal: true

module Lyre::History
  extend self

  ANSWERING = %w[model tool].freeze
  ASKING = %w[owner job].freeze
  SAID = %w[owner model].freeze
  OPENING = %w[owner job].freeze

  def last_said(entries, count)
    entries
      .filter_map { |entry| carried(entry) }
      .last(count)
      .drop_while { |entry| !OPENING.include?(source_of(entry)) }
  end

  def before_last_turn(entries, messages:)
    first = Lyre::State::Transcript.messages_in(entries).last(messages).first
    entries.take_while { |entry| !entry.equal?(first) }
  end

  def turn_of(entries, refs)
    return [] if refs.empty?

    messages = Lyre::State::Transcript.messages_in(entries)
    question, *later = messages.drop(messages.rindex { |entry| entry.message[:ref] == refs.first } || messages.size)
    answer = later
      .take_while { |entry| !ASKING.include?(source_of(entry)) || refs.include?(entry.message[:ref]) }
      .select { |entry| ANSWERING.include?(source_of(entry)) || refs.include?(entry.message[:ref]) }
    [question, *answer].compact
  end

  private

  def carried(entry)
    case entry
    when Lyre::State::Line
      copy({role: "assistant", content: entry.text, source: "lyre"}, entry.recorded_at)
    when Riffer::Rig::Stores::MessageEntry
      saved = entry.message
      said(saved, entry.recorded_at) if saved[:carried] || SAID.include?(source_of(entry)) || saved[:job]
    end
  end

  def said(saved, recorded_at)
    message = Riffer::Messages::Base.from_hash(saved)
    content = saved[:said] || message.content
    return if content.strip.empty?

    origin = saved.slice(:source, :ref, :job)
    if origin.fetch(:source) == "owner"
      origin = {**origin, said: content}
      content = Lyre::TimeStamp.add(content, Time.new(recorded_at.to_s))
    end

    copy({role: message.role.to_s, content:, **origin}, recorded_at)
  end

  def copy(message, recorded_at)
    Riffer::Rig::Stores::MessageEntry.new(message: {**message, carried: true}, recorded_at:)
  end

  def source_of(entry) = entry.message.fetch(:source)
end
