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

  def record(runtime, sessions, clock:)
    runtime.on_message do |message|
      sessions.append(
        runtime.id,
        Riffer::Rig::Stores::MessageEntry.new(
          message: {**message.to_h, source: source_of(message)},
          recorded_at: timestamp(clock)
        )
      )
    end
  end

  def snapshot(id, entries)
    messages = messages_in(entries).map(&:message)
    head, conversation = messages.partition { |message| message.fetch(:role) == "system" }
    {id:, messages: head + conversation, model: nil, reasoning: nil, skills: []}
  end

  def last_at(entries)
    times = entries.filter_map { |entry| entry.recorded_at unless entry.is_a?(Riffer::Rig::Stores::Header) }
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

  def source_of(message)
    case message
    when Riffer::Messages::Assistant
      "model"
    when Riffer::Messages::Tool
      "tool"
    else
      message.instance_of?(Riffer::Messages::User) ? "owner" : "lyre"
    end
  end
end
