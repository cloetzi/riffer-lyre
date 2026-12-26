# frozen_string_literal: true

module Lyre::State::Transcript
  extend self

  FORMAT_VERSION = 1
  FRACTION_DIGITS = 3

  def start(runtime, sessions, conversation:, previous:, carried:, clock:)
    id = runtime.id
    recorded_at = timestamp(clock)
    episode = Lyre::State::Episode.new(id:, conversation:, previous:, recorded_at:)
    [header(runtime, recorded_at), episode, *carried].each { |entry| sessions.append(id, entry) }
  end

  def record(runtime, sessions, prompt:, clock:)
    runtime.on_message do |message|
      sessions.append(
        runtime.id,
        Riffer::Rig::Stores::MessageEntry.new(
          message: {**message.to_h, **origin_of(message, prompt.call)},
          recorded_at: timestamp(clock)
        )
      )
    end
  end

  def note(id, sessions, line, clock:)
    entry = Lyre::State::Line.new(text: line, recorded_at: timestamp(clock))
    sessions.append(id, entry)
    entry
  end

  def withdraw(id, sessions, ref, clock:)
    sessions.append(id, Lyre::State::Withdrawal.new(ref:, recorded_at: timestamp(clock)))
  end

  def standing(entries)
    withdrawn = entries
      .each_with_index
      .filter_map { |entry, index| [entry.ref, index] if entry.is_a?(Lyre::State::Withdrawal) }
      .to_h
    entries.each_with_index.filter_map do |entry, index|
      entry unless entry.is_a?(Riffer::Rig::Stores::MessageEntry) && index < withdrawn.fetch(entry.message[:ref], 0)
    end
  end

  def snapshot(id, entries)
    messages = messages_in(entries).map(&:message)
    head, conversation = messages.partition { |message| message.fetch(:role) == "system" }
    {id:, messages: head + conversation, model: nil, reasoning: nil, skills: []}
  end

  def last_at(entries)
    times = entries.filter_map do |entry|
      case entry
      when Riffer::Rig::Stores::MessageEntry, Lyre::State::Episode
        entry.recorded_at
      end
    end

    Time.new(times.last)
  end

  def messages_in(entries)
    entries.flat_map { |entry| entry.is_a?(Riffer::Rig::Stores::MessageEntry) ? [entry] : [] }
  end

  private

  def timestamp(clock) = clock.call.getutc.iso8601(FRACTION_DIGITS)

  def header(runtime, now)
    Riffer::Rig::Stores::Header.new(
      schema_version: FORMAT_VERSION,
      id: runtime.id,
      cwd: runtime.cwd,
      created_at: now,
      model: runtime.model,
      riffer_rig_version: Riffer::Rig::VERSION,
      riffer_version: Riffer::VERSION,
      title: ""
    )
  end

  def origin_of(message, prompt)
    case message.role
    when :assistant
      {source: "model"}
    when :tool
      {source: "tool"}
    when :user
      message.content == prompt.text ? prompt.to_h.slice(:source, :ref, :said).compact : {source: "lyre"}
    else
      {source: "lyre"}
    end
  end
end
