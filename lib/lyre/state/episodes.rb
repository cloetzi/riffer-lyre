# frozen_string_literal: true

class Lyre::State::Episodes
  SECONDS_PER_HOUR = 3600

  # @dynamic conversation, sessions
  attr_reader :conversation, :sessions

  def initialize(conversation, sessions:, settings:, fingerprint:, clock:, closed:)
    @conversation = conversation
    @sessions = sessions
    @settings = settings
    @fingerprint = fingerprint
    @clock = clock
    @closed = closed
    @latest = sessions.latest_episode(conversation)
    saved = read
    @reason = saved
      .filter_map { |entry| entry.reason if entry.is_a?(Lyre::State::Closing) }
      .first
    @open = !@latest.nil? && @reason.nil?
    @used_at = @latest ? Lyre::State::Transcript.last_at(saved) : clock.call
  end

  def open? = @open

  def id = @latest&.id

  def previous
    latest = @latest
    latest && @open ? latest.previous : id
  end

  def awaited
    @latest if @reason == "full"
  end

  def full?(tokens) = tokens > @settings.max_tokens

  def over
    latest = @latest
    return unless latest && @open
    return "quiet" if @clock.call >= quiet_from

    "changed" unless latest.fingerprint == @fingerprint
  end

  def quiet_at
    quiet_from if @open
  end

  def workspace
    @workspace ||= @latest&.then { |latest| first_without_pause(latest).id }
  end

  def live_workspace
    workspace if (@open || awaited) && @clock.call < quiet_from
  end

  def entries = @carried || read

  def media
    @open ? Lyre::State::Transcript.attachments_in(entries).filter_map { |saved| saved.fetch(:sha256) } : []
  end

  def files = @open ? Lyre::State::Transcript.files_in(entries) : {}

  def unproven_photos
    saved = Lyre::State::Transcript.messages_in(entries)
    answered = saved.rindex { |entry| entry.message.fetch(:source) == "model" } || 0
    proven = Lyre::State::Transcript.photos_in(saved.take(answered))
    Lyre::State::Transcript.photos_in(saved.drop(answered)).uniq - proven
  end

  def left_out
    latest = @latest
    latest && @open ? Lyre::State::Transcript.left_out(@sessions.read(latest.id)) : []
  end

  def leave_out(photos)
    photos.each { |sha256| append(Lyre::State::LeftOut.new(sha256:, recorded_at: timestamp)) }
  end

  def close(reason, carry: nil)
    latest = @latest
    return unless latest

    append(Lyre::State::Closing.new(reason:, recorded_at: timestamp))
    @reason = reason
    @open = false
    @carried = carry
    @closed.call(latest)
  end

  def erased
    @open = false
    @carried = nil
  end

  def carry(entries)
    @carried = entries
  end

  def carried = Lyre::History.last_said(entries, @settings.carry_messages)

  def start(runtime, carried)
    now = timestamp
    latest = Lyre::State::Episode.new(
      id: runtime.id,
      conversation: @conversation,
      previous: id,
      fingerprint: @fingerprint,
      recorded_at: now
    )
    @sessions.start(latest.id, [Lyre::State::Transcript.header(runtime, now), latest, *carried])
    @workspace = awaited && @clock.call < quiet_from ? workspace : latest.id
    @latest = latest
    @reason = nil
    @open = true
    @used_at = @clock.call
    @carried = nil
  end

  def save(message, prompt)
    saved = Lyre::State::Transcript.with_origin(message, prompt)
    append(Riffer::Rig::Stores::MessageEntry.new(message: saved, recorded_at: timestamp))
    @used_at = @clock.call if saved.fetch(:source) == "owner"
  end

  def save_images(message, attachments)
    saved = {role: "user", content: message.content, id: message.id, source: "tool", attachments:}
    append(Riffer::Rig::Stores::MessageEntry.new(message: saved, recorded_at: timestamp))
  end

  def say(text, job:)
    message = {role: "assistant", content: text, source: "job", job:}
    append(Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at: timestamp))
  end

  def note(line)
    entry = Lyre::State::Line.new(text: line, recorded_at: timestamp)
    append(entry)
    carried = @carried
    @carried = [*carried, entry] if carried
  end

  def withdraw(ref)
    append(Lyre::State::Withdrawal.new(ref:, recorded_at: timestamp))
  end

  private

  def quiet_from = @used_at + (@settings.idle_hours * SECONDS_PER_HOUR)

  def first_without_pause(episode)
    previous = episode.previous
    return episode unless previous

    before = @sessions.read(previous)
    full = before.any? { |entry| entry.is_a?(Lyre::State::Closing) && entry.reason == "full" }
    earlier = before.find { |entry| entry.is_a?(Lyre::State::Episode) }
    full && earlier.is_a?(Lyre::State::Episode) ? first_without_pause(earlier) : episode
  end

  def read
    latest = @latest
    latest ? Lyre::State::Transcript.standing(@sessions.read(latest.id)) : []
  end

  def append(entry)
    latest = @latest
    @sessions.append(latest.id, entry) if latest
  end

  def timestamp = Lyre::State::Transcript.timestamp(@clock.call)
end
