# frozen_string_literal: true

module Lyre::History
  extend self

  ANSWERING = %w[model tool].freeze
  ASKING = %w[owner job].freeze
  SAID = %w[owner job model].freeze

  def last_said(entries, count)
    without_silent_runs(entries)
      .filter_map { |entry| carried(entry) }
      .last(count)
      .drop_while { |entry| !ASKING.include?(source_of(entry)) }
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

  def without_silent_runs(entries)
    entries.slice_before { |entry| asks?(entry) }.flat_map do |turn|
      silent = asks?(turn.first, "job") && turn.any? { |entry| silent?(entry) }
      silent ? turn.grep(Lyre::State::Line) : turn
    end
  end

  def asks?(entry, source = nil)
    entry.is_a?(Riffer::Rig::Stores::MessageEntry) && (source ? [source] : ASKING).include?(source_of(entry))
  end

  def silent?(entry)
    entry.is_a?(Riffer::Rig::Stores::MessageEntry) &&
      source_of(entry) == "model" &&
      Lyre::Silence.kept?(text_of(entry.message))
  end

  def carried(entry)
    case entry
    when Lyre::State::Line
      copy({role: "assistant", content: entry.text, source: "lyre"}, entry.recorded_at)
    when Riffer::Rig::Stores::MessageEntry
      saved = entry.message
      said(saved, entry.recorded_at) if saved[:carried] || SAID.include?(source_of(entry))
    end
  end

  def said(saved, recorded_at)
    words = saved[:said] || text_of(saved)
    content = Lyre::Placeholder.add_saved(words, saved)
    return if content.strip.empty?

    origin = saved.slice(:source, :ref, :job)
    if origin.fetch(:source) == "owner"
      origin = {**origin, said: words, attachments: without_files(saved)}.compact
      content = Lyre::TimeStamp.add(content, Time.new(recorded_at.to_s))
    end

    copy({role: saved.fetch(:role), content:, **origin}, recorded_at)
  end

  def without_files(saved)
    saved[:attachments]&.map { |attachment| {**attachment, sha256: nil} }
  end

  def copy(message, recorded_at)
    Riffer::Rig::Stores::MessageEntry.new(message: {**message, carried: true}, recorded_at:)
  end

  def text_of(message) = Riffer::Messages::Base.from_hash(message).content

  def source_of(entry) = entry.message.fetch(:source)
end
