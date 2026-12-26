# frozen_string_literal: true

require "securerandom"

class Lyre::State::Journal
  Run = Data.define(:id, :room, :prompt, :sent_at)
  Saying = Data.define(:id, :room, :text, :job)

  LONGEST = 1000

  # @dynamic position
  attr_reader :position

  def initialize(path, writes, longest: LONGEST)
    @path = path
    @writes = writes
    @longest = longest
    @mutex = Mutex.new
    @incoming = Lyre::State::Journal::Incoming.new
    @outgoing = Lyre::State::Journal::Outgoing.new
    @length = 0
    Lyre::State::Lines.read(path).each { |line| apply(line) } if File.exist?(path)
  end

  def entries = @mutex.synchronize { @incoming.entries }

  def known?(id) = @mutex.synchronize { @incoming.known?(id) }

  def room = @mutex.synchronize { @incoming.room }

  def receive(cause)
    @mutex.synchronize { add(Lyre::State::Journal::Incoming.line_of(cause)) }
  end

  def start(id, prompt)
    @mutex.synchronize { add({type: "started", id:, prompt: prompt.to_h}) }
  end

  def write(cause, room, text, last:)
    text = Lyre::State::Journal::Outgoing::Text.new(id: SecureRandom.uuid_v7, cause:, room:, text:, last:)
    @mutex.synchronize { add(Lyre::State::Journal::Outgoing.line_of(text)) }
    text
  end

  def texts = @mutex.synchronize { @outgoing.texts }

  def arrive(id)
    @mutex.synchronize { add({type: "arrived", id:}) }
  end

  def answer(id)
    @mutex.synchronize { add({type: "answered", id:}) }
  end

  def finish(id)
    @mutex.synchronize { add({type: "done", id:}) }
  end

  def move_to(position)
    @mutex.synchronize do
      add({type: "position", position:})
      shorten if @length > @longest
    end
  end

  private

  def add(line)
    @writes.share { Lyre::State::Lines.append(@path, line, create: true) }
    apply(line)
  end

  def apply(line)
    @length += 1
    @position = line.fetch(:position) if line.fetch(:type) == "position"
    @incoming.apply(line)
    @outgoing.apply(line)
  end

  def shorten
    lines = [*@incoming.lines, *@outgoing.lines, {type: "position", position: @position}]
    @writes.share { Lyre::State::Lines.replace(@path, lines) }
    @length = lines.size
  end
end
