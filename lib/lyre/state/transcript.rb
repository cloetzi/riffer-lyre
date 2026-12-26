# frozen_string_literal: true

module Lyre::State::Transcript
  extend self

  FORMAT_VERSION = 1
  FRACTION_DIGITS = 3

  def record(runtime, sessions, clock:)
    started = sessions.read(runtime.id).any?
    runtime.on_message do |message|
      now = clock.call.getutc.iso8601(FRACTION_DIGITS)
      sessions.append(runtime.id, header(runtime, now)) unless started
      started = true
      sessions.append(
        runtime.id,
        Riffer::Rig::Stores::MessageEntry.new(
          message: {**message.to_h, source: source_of(message)},
          recorded_at: now
        )
      )
    end
  end

  def snapshot(sessions, id)
    messages = sessions.read(id).filter_map do |entry|
      entry.message if entry.is_a?(Riffer::Rig::Stores::MessageEntry)
    end

    {id:, messages:, model: nil, reasoning: nil, skills: []}
  end

  private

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
