# frozen_string_literal: true

class Lyre::State::Journal::Outgoing
  Text = Data.define(:id, :cause, :room, :text, :last, :filename)

  def self.line_of(text) = {type: "text", **text.to_h}

  def initialize
    @texts = {}
  end

  def texts = @texts.values

  def room_of(id) = @texts.fetch(id).room

  def apply(line)
    case line.fetch(:type)
    when "text"
      text = text_from(line)
      @texts[text.id] = text
    when "arrived"
      @texts.delete(line.fetch(:id))
    when "done"
      @texts.delete_if { |_id, text| text.cause == line.fetch(:id) }
    end
  end

  def lines = texts.map { |text| Lyre::State::Journal::Outgoing.line_of(text) }

  private

  def text_from(line)
    Text.new(
      id: line.fetch(:id),
      cause: line.fetch(:cause),
      room: line.fetch(:room),
      text: line.fetch(:text),
      last: line.fetch(:last),
      filename: line[:filename]
    )
  end
end
