# frozen_string_literal: true

module Lyre::State::Transcript
  extend self

  FORMAT_VERSION = 1
  LYRE_BEGAN = {role: "user", content: "(You wrote first.)"}.freeze
  FRACTION_DIGITS = 3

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

  def timestamp(time) = time.getutc.iso8601(FRACTION_DIGITS)

  def with_origin(message, prompt) = {**message.to_h, **origin_of(message, prompt)}

  def standing(entries)
    withdrawn = entries
      .each_with_index
      .filter_map { |entry, index| [entry.ref, index] if entry.is_a?(Lyre::State::Withdrawal) }
      .to_h
    left_out = left_out(entries)
    entries.each_with_index.filter_map do |entry, index|
      next entry unless entry.is_a?(Riffer::Rig::Stores::MessageEntry)

      without_photos(entry, left_out) unless index < withdrawn.fetch(entry.message[:ref], 0)
    end
  end

  def left_out(entries) = entries.filter_map { |entry| entry.sha256 if entry.is_a?(Lyre::State::LeftOut) }

  def snapshot(id, entries)
    messages = messages_in(entries).map(&:message)
    head, conversation = messages.partition { |message| message.fetch(:role) == "system" }
    conversation = [LYRE_BEGAN, *conversation] if conversation.first&.fetch(:role) == "assistant"
    {id:, messages: head + conversation, model: nil, reasoning: nil, skills: []}
  end

  def last_at(entries)
    times = entries.filter_map do |entry|
      case entry
      when Riffer::Rig::Stores::MessageEntry
        entry.recorded_at if entry.message[:source] == "owner" && !entry.message[:carried]
      when Lyre::State::Episode
        entry.recorded_at
      end
    end

    Time.new(times.last)
  end

  def messages_in(entries)
    entries.flat_map { |entry| entry.is_a?(Riffer::Rig::Stores::MessageEntry) ? [entry] : [] }
  end

  def attachments_in(entries) = messages_in(entries).flat_map { |entry| entry.message.fetch(:attachments, []) }

  def photos_in(entries)
    attachments_in(entries).filter_map { |saved| saved.fetch(:sha256) if saved.fetch(:kind) == "photo" }
  end

  def files_in(entries)
    named = attachments_in(entries).select { |saved| saved.key?(:filename) }
    named.to_h { |saved| [saved.fetch(:filename), saved.fetch(:sha256)] }
  end

  private

  def without_photos(entry, names)
    attachments = entry.message[:attachments]
    return entry unless attachments&.any? { |attachment| names.include?(attachment.fetch(:sha256)) }

    left = attachments.map do |attachment|
      names.include?(attachment.fetch(:sha256)) ? {**attachment, sha256: nil} : attachment
    end

    Riffer::Rig::Stores::MessageEntry.new(
      message: {**entry.message, attachments: left},
      recorded_at: entry.recorded_at
    )
  end

  def origin_of(message, prompt)
    case message.role
    when :assistant
      {source: "model"}
    when :tool
      {source: "tool"}
    when :user
      message.content == prompt.text ? origin_of_prompt(prompt) : {source: "lyre"}
    else
      {source: "lyre"}
    end
  end

  def origin_of_prompt(prompt)
    origin = prompt.to_h.slice(:source, :ref, :said).compact
    return origin if prompt.attachments.empty?

    {**origin, attachments: prompt.attachments.map { |sent| saved_attachment(sent) }}
  end

  def saved_attachment(sent)
    saved = sent.to_h
    saved.slice(:kind, :media_type, :sha256).merge(saved.slice(:filename).compact)
  end
end
