# frozen_string_literal: true

module Lyre::State::Entries
  extend self

  def dump(entry)
    case entry
    when Riffer::Rig::Stores::Header
      dump_header(entry)
    when Lyre::State::Episode
      {type: "episode", **entry.to_h}
    when Lyre::State::Line
      {type: "line", source: "lyre", **entry.to_h}
    when Lyre::State::Withdrawal
      {type: "withdrawal", **entry.to_h}
    when Lyre::State::LeftOut
      {type: "left_out", **entry.to_h}
    when Lyre::State::Closing
      {type: "closing", **entry.to_h}
    when Lyre::State::Review
      {type: "review", **entry.to_h}
    when Lyre::State::Offer
      {type: "offer", **entry.to_h}
    when Riffer::Rig::Stores::MessageEntry
      {type: "message", message: entry.message, recorded_at: entry.recorded_at}
    when Riffer::Rig::Stores::ModelEntry
      {type: "model", model: entry.model, recorded_at: entry.recorded_at}
    when Riffer::Rig::Stores::ReasoningEntry
      {type: "reasoning", reasoning: entry.reasoning, recorded_at: entry.recorded_at}
    else
      {type: "skill", skill: entry.skill, recorded_at: entry.recorded_at}
    end
  end

  def load(saved, updated:)
    type = saved.fetch(:type)
    return load_header(saved, updated) if type == "header"

    recorded_at = saved.fetch(:recorded_at)
    case type
    when "episode"
      Lyre::State::Episode.new(
        id: saved.fetch(:id),
        conversation: saved.fetch(:conversation),
        previous: saved.fetch(:previous),
        fingerprint: saved.fetch(:fingerprint),
        recorded_at:
      )
    when "line"
      Lyre::State::Line.new(text: saved.fetch(:text), recorded_at:)
    when "withdrawal"
      Lyre::State::Withdrawal.new(ref: saved.fetch(:ref), recorded_at:)
    when "left_out"
      Lyre::State::LeftOut.new(sha256: saved.fetch(:sha256), recorded_at:)
    when "closing"
      Lyre::State::Closing.new(reason: saved.fetch(:reason), recorded_at:)
    when "review"
      Lyre::State::Review.new(outcome: saved.fetch(:outcome), lines: saved.fetch(:lines), recorded_at:)
    when "offer"
      Lyre::State::Offer.new(
        episode: saved.fetch(:episode),
        kind: saved.fetch(:kind),
        name: saved.fetch(:name),
        status: saved.fetch(:status),
        recorded_at:
      )
    when "message"
      Riffer::Rig::Stores::MessageEntry.new(message: saved.fetch(:message), recorded_at:)
    when "model"
      Riffer::Rig::Stores::ModelEntry.new(model: saved.fetch(:model), recorded_at:)
    when "reasoning"
      Riffer::Rig::Stores::ReasoningEntry.new(reasoning: saved.fetch(:reasoning), recorded_at:)
    when "skill"
      Riffer::Rig::Stores::SkillEntry.new(skill: saved.fetch(:skill), recorded_at:)
    else
      raise ArgumentError, "unknown entry type #{type.inspect}"
    end
  end

  private

  def dump_header(header)
    {
      type: "header",
      schema_version: header.schema_version,
      id: header.id,
      cwd: header.cwd,
      created_at: header.created_at,
      model: header.model,
      riffer_rig_version: header.riffer_rig_version,
      riffer_version: header.riffer_version,
      title: header.title
    }
  end

  def load_header(saved, updated)
    Riffer::Rig::Stores::Header.new(
      schema_version: saved.fetch(:schema_version),
      id: saved.fetch(:id),
      cwd: saved.fetch(:cwd),
      created_at: saved.fetch(:created_at),
      model: saved.fetch(:model),
      riffer_rig_version: saved.fetch(:riffer_rig_version),
      riffer_version: saved.fetch(:riffer_version),
      title: saved.fetch(:title),
      updated: updated
    )
  end
end
