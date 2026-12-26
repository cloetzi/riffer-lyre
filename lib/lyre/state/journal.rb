# frozen_string_literal: true

class Lyre::State::Journal
  Text = Data.define(:text, :last)
  Entry = Data.define(:message, :prompt, :texts, :answered)

  LONGEST = 1000

  # @dynamic position
  attr_reader :position

  def initialize(path, writes, longest: LONGEST)
    @path = path
    @writes = writes
    @longest = longest
    @mutex = Mutex.new
    @entries = {}
    @known = []
    @length = 0
    Lyre::State::Lines.read(path).each { |line| apply(line) } if File.exist?(path)
  end

  def entries = @mutex.synchronize { @entries.values }

  def known?(id) = @mutex.synchronize { @known.include?(id) || @entries.key?(id) }

  def receive(message)
    @mutex.synchronize { add(received(message)) }
  end

  def start(id, prompt)
    @mutex.synchronize { add({type: "started", id:, prompt: prompt.to_h}) }
  end

  def write(id, text, last:)
    @mutex.synchronize do
      number = @entries.fetch(id).texts.size
      add({type: "text", id:, text:, last:})
      number
    end
  end

  def texts(id) = @mutex.synchronize { @entries.fetch(id).texts }

  def answer(id)
    @mutex.synchronize { add({type: "answered", id:}) }
  end

  def answered?(id)
    @mutex.synchronize do
      entry = @entries.fetch(id)
      entry.answered || entry.texts.any?(&:last)
    end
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
    case line.fetch(:type)
    when "received"
      add_entry(line)
    when "started"
      change(line) { |entry| entry.with(prompt: prompt_from(line.fetch(:prompt))) }
    when "text"
      text = Text.new(text: line.fetch(:text), last: line.fetch(:last))
      change(line) { |entry| entry.with(texts: [*entry.texts, text]) }
    when "answered"
      change(line) { |entry| entry.with(answered: true) }
    when "done"
      @entries.delete(line.fetch(:id))
    else
      @position = line.fetch(:position)
      @known = []
    end
  end

  def prompt_from(saved)
    Lyre::Prompt.new(
      text: saved.fetch(:text),
      source: saved.fetch(:source),
      ref: saved.fetch(:ref),
      said: saved.fetch(:said)
    )
  end

  def add_entry(line)
    message = Lyre::Channel::Message.new(
      channel: line.fetch(:channel),
      room: line.fetch(:room),
      sender: line.fetch(:sender),
      text: line.fetch(:text),
      id: line.fetch(:id),
      sent_at: Time.at(0, line.fetch(:sent_at_ms), :millisecond)
    )
    @known << message.id
    @entries[message.id] = Entry.new(message:, prompt: nil, texts: [], answered: false)
  end

  def change(line)
    id = line.fetch(:id)
    @entries[id] = yield(@entries.fetch(id))
  end

  def shorten
    lines = @entries.values.flat_map { |entry| lines_of(entry) } + [{type: "position", position: @position}]
    @writes.share { Lyre::State::Lines.replace(@path, lines) }
    @length = lines.size
  end

  def lines_of(entry)
    id = entry.message.id
    prompt = entry.prompt
    texts = entry.texts.map { |text| {type: "text", id:, text: text.text, last: text.last} }
    [
      received(entry.message),
      ({type: "started", id:, prompt: prompt.to_h} if prompt),
      *texts,
      ({type: "answered", id:} if entry.answered)
    ].compact
  end

  def received(message)
    {
      type: "received",
      id: message.id,
      channel: message.channel,
      room: message.room,
      sender: message.sender,
      text: message.text,
      sent_at_ms: (message.sent_at.to_r * 1000).to_i
    }
  end
end
