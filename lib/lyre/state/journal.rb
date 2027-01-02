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
    @files = "#{path.delete_suffix(".jsonl")}.files"
    read_again
    delete_arrived
  end

  def entries = @mutex.synchronize { @incoming.entries }

  def known?(id) = @mutex.synchronize { @incoming.known?(id) }

  def room = @mutex.synchronize { @incoming.room }

  def receive(cause)
    @mutex.synchronize { add(Lyre::State::Journal::Incoming.line_of(cause)) }
  end

  def start(id, prompts)
    prompts = prompts.map { |prompt| Lyre::State::Journal::Incoming.line_of_prompt(prompt) }
    @mutex.synchronize { add({type: "started", id:, prompts:}) }
  end

  def join(turn, prompt)
    line = {type: "joined", id: prompt.ref, turn:, prompt: Lyre::State::Journal::Incoming.line_of_prompt(prompt)}
    @mutex.synchronize { add(line) }
  end

  def write(cause, room, text, last:)
    text = Lyre::State::Journal::Outgoing::Text.new(id: new_id, cause:, room:, text:, last:, filename: nil)
    @mutex.synchronize { add(Lyre::State::Journal::Outgoing.line_of(text)) }
    text
  end

  def write_file(cause, room, bytes, filename:, caption:)
    file = Lyre::State::Journal::Outgoing::Text.new(id: new_id, cause:, room:, text: caption, last: false, filename:)
    @mutex.synchronize do
      @writes.share { Lyre::State::Folder.replace_file(File.join(Lyre::State::Folder.create(@files), file.id), bytes) }
      add(Lyre::State::Journal::Outgoing.line_of(file))
    end

    file
  end

  def file_of(id)
    path = File.join(@files, id)
    path if File.exist?(path)
  end

  def texts = @mutex.synchronize { @outgoing.texts }

  def arrive(id, shown)
    @mutex.synchronize do
      room = @outgoing.room_of(id)
      shown.each { |part| add(Lyre::State::Journal::Recent.line_of(part.id, room, part.text)) }
      add({type: "arrived", id:})
      delete_arrived
    end
  end

  def piece_of(id, room) = @mutex.synchronize { read_again.piece_of(id, room) }

  def answer(id)
    @mutex.synchronize { add({type: "answered", id:}) }
  end

  def finish(id)
    @mutex.synchronize do
      add({type: "done", id:})
      delete_arrived
    end
  end

  def move_to(position)
    @mutex.synchronize do
      add({type: "position", position:}) if position != @position || @incoming.any_known?
      shorten if @length > @longest
    end
  end

  private

  def new_id = SecureRandom.uuid_v7

  def delete_arrived
    arrived = Dir.glob("*", base: @files) - @outgoing.texts.map(&:id)
    @writes.share { arrived.each { |name| File.delete(File.join(@files, name)) } } if arrived.any?
  end

  def read_again
    @incoming = Lyre::State::Journal::Incoming.new
    @outgoing = Lyre::State::Journal::Outgoing.new
    @recent = Lyre::State::Journal::Recent.new(kept: @longest / 2)
    @length = 0
    Lyre::State::Lines.read(@path).each { |line| apply(line) } if File.exist?(@path)
    @recent
  end

  def add(line)
    @writes.share { Lyre::State::Lines.append(@path, line, create: true) }
    apply(line)
  end

  def apply(line)
    @length += 1
    @position = line.fetch(:position) if line.fetch(:type) == "position"
    @incoming.apply(line)
    @outgoing.apply(line)
    @recent.apply(line)
  end

  def shorten
    @writes.share do
      read_again
      lines = [*@recent.lines, *@incoming.lines, *@outgoing.lines, {type: "position", position: @position}]
      Lyre::State::Lines.replace(@path, lines)
      @length = lines.size
    end
  end
end
