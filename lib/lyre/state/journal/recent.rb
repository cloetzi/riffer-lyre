# frozen_string_literal: true

class Lyre::State::Journal::Recent
  LONGEST = 300

  def self.line_of(id, room, text)
    words = text.split.join(" ")
    {type: "recent", id:, room:, text: words.size > LONGEST ? "#{words[...LONGEST]}…" : words}
  end

  def initialize(kept:)
    @kept = kept
    @lines = {}
  end

  def piece_of(id, room)
    line = @lines[id]
    line.fetch(:text) if line && line.fetch(:room) == room
  end

  def apply(line)
    case line.fetch(:type)
    when "received"
      text = Lyre::Placeholder.add_saved(line.fetch(:text), line)
      keep(Lyre::State::Journal::Recent.line_of(line.fetch(:id), line.fetch(:room), text))
    when "recent"
      keep(line)
    end
  end

  def lines = @lines.values

  private

  def keep(line)
    id = line.fetch(:id)
    @lines.delete(id)
    @lines[id] = line
    @lines.shift if @lines.size > @kept
  end
end
