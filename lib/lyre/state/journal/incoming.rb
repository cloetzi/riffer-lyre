# frozen_string_literal: true

class Lyre::State::Journal::Incoming
  Entry = Data.define(:cause, :turn, :prompts, :answered)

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

  def any_known? = @known.any?

  def apply(line)
    case line.fetch(:type)
    when "received"
      receive(message_from(line))
    when "run"
      add(run_from(line))
    when "saying"
      add(saying_from(line))
    when "started"
      change(line.fetch(:id)) { |entry| entry.with(prompts: prompts_from(line.fetch(:prompts))) }
    when "joined"
      prompts = prompts_from([line.fetch(:prompt)])
      change(line.fetch(:id)) { |entry| entry.with(turn: line.fetch(:turn), prompts:) }
    when "text"
      answer(line.fetch(:cause)) if line.fetch(:last)
    when "answered"
      answer(line.fetch(:id))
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
    @entries[cause.id] = Entry.new(cause:, turn: cause.id, prompts: [], answered: false)
  end

  def change(id)
    @entries[id] = yield(@entries.fetch(id))
  end

  def answer(id)
    turn = @entries.fetch(id).turn
    @entries.transform_values! { |entry| entry.turn == turn ? entry.with(answered: true) : entry }
  end

  def lines_of(entry)
    id = entry.cause.id
    [
      Lyre::State::Journal::Incoming.line_of(entry.cause),
      start_of(entry, entry.prompts.map(&:to_h)),
      ({type: "answered", id:} if entry.answered)
    ]
  end

  def start_of(entry, prompts)
    id = entry.cause.id
    turn = entry.turn
    return {type: "joined", id:, turn:, prompt: prompts.first} unless turn == id

    {type: "started", id:, prompts:} if prompts.any?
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

  def prompts_from(saved) = saved.map { |prompt| prompt_from(prompt) }

  def time_from(line) = Time.at(0, line.fetch(:sent_at_ms), :millisecond)
end
