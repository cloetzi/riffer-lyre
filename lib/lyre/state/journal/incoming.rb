# frozen_string_literal: true

class Lyre::State::Journal::Incoming
  Entry = Data.define(:cause, :prompt, :answered)

  # @dynamic room
  attr_reader :room

  def self.line_of(cause)
    case cause
    when Lyre::Channel::Message
      {type: "received", **cause.to_h.except(:sent_at), sent_at_ms: milliseconds(cause.sent_at)}
    when Lyre::State::Journal::Run
      sent_at_ms = milliseconds(cause.sent_at)
      {type: "run", id: cause.id, room: cause.room, prompt: cause.prompt.to_h, sent_at_ms:}
    else
      {type: "saying", **cause.to_h}
    end
  end

  def self.milliseconds(time) = (time.to_r * 1000).to_i
  private_class_method :milliseconds

  def initialize
    @entries = {}
    @known = []
  end

  def entries = @entries.values

  def known?(id) = @known.include?(id) || @entries.key?(id)

  def apply(line)
    case line.fetch(:type)
    when "received"
      receive(message_from(line))
    when "run"
      add(run_from(line))
    when "saying"
      add(saying_from(line))
    when "started"
      change(line.fetch(:id)) { |entry| entry.with(prompt: prompt_from(line.fetch(:prompt))) }
    when "text"
      change(line.fetch(:cause)) { |entry| entry.with(answered: true) } if line.fetch(:last)
    when "answered"
      change(line.fetch(:id)) { |entry| entry.with(answered: true) }
    when "done"
      @entries.delete(line.fetch(:id))
    when "room"
      @room = line.fetch(:room)
    when "position"
      @known = []
    end
  end

  def lines
    [*entries.flat_map { |entry| lines_of(entry) }, ({type: "room", room:} if room)].compact
  end

  private

  def receive(message)
    @known << message.id
    @room = message.room
    add(message)
  end

  def add(cause)
    @entries[cause.id] = Entry.new(cause:, prompt: nil, answered: false)
  end

  def change(id)
    @entries[id] = yield(@entries.fetch(id))
  end

  def lines_of(entry)
    id = entry.cause.id
    prompt = entry.prompt
    [
      Lyre::State::Journal::Incoming.line_of(entry.cause),
      ({type: "started", id:, prompt: prompt.to_h} if prompt),
      ({type: "answered", id:} if entry.answered)
    ]
  end

  def message_from(line)
    Lyre::Channel::Message.new(
      channel: line.fetch(:channel),
      room: line.fetch(:room),
      sender: line.fetch(:sender),
      text: line.fetch(:text),
      id: line.fetch(:id),
      sent_at: time_from(line),
      reply_to: line.fetch(:reply_to)
    )
  end

  def run_from(line)
    Lyre::State::Journal::Run.new(
      id: line.fetch(:id),
      room: line.fetch(:room),
      prompt: prompt_from(line.fetch(:prompt)),
      sent_at: time_from(line)
    )
  end

  def saying_from(line)
    Lyre::State::Journal::Saying.new(
      id: line.fetch(:id),
      room: line.fetch(:room),
      text: line.fetch(:text),
      job: line.fetch(:job)
    )
  end

  def prompt_from(saved)
    Lyre::Prompt.new(
      text: saved.fetch(:text),
      source: saved.fetch(:source),
      ref: saved.fetch(:ref),
      said: saved.fetch(:said)
    )
  end

  def time_from(line) = Time.at(0, line.fetch(:sent_at_ms), :millisecond)
end
