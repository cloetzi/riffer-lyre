# frozen_string_literal: true

class Lyre::Daemon::RoomOutput
  def initialize(channel, journal, room:, id:)
    @channel = channel
    @journal = journal
    @room = room
    @id = id
    @text = +""
    @unsent = false
  end

  def during_turn(prompt)
    @journal.start(@id, prompt)
    @channel.show_typing(@room, true)
    yield
  ensure
    @channel.show_typing(@room, false)
  end

  def text(piece)
    @text << piece
  end

  def end_text = write_text(last: false)

  def end_answer = write_text(last: true)

  def notice(line) = write(line, last: false)

  def last_notice(line) = write(line, last: true)

  def answered? = @journal.texts(@id).any?(&:last)

  def send_again
    texts = @journal.texts(@id)
    last = texts.index(&:last) || texts.size
    texts[..last].to_a.each_with_index { |text, number| deliver(number, text.text) }
  end

  def done
    @journal.finish(@id) unless @unsent
  end

  private

  def write_text(last:)
    text = @text.strip
    @text = +""
    write(text, last:) unless text.empty?
  end

  def write(text, last:)
    deliver(@journal.write(@id, text, last:), text)
  end

  def deliver(number, text)
    @unsent = true
    @channel.send_text(@room, text, id: "#{@id}-#{number}")
    @unsent = false
  end
end
