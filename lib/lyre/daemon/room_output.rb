# frozen_string_literal: true

class Lyre::Daemon::RoomOutput
  def initialize(channel, journal, outbox, room:, id:)
    @channel = channel
    @journal = journal
    @outbox = outbox
    @room = room
    @id = id
    @text = +""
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

  def answered? = @journal.answered?(@id)

  def send_again
    @journal.texts(@id).each_with_index { |text, number| @outbox.send_text(@id, number, text.text) }
  end

  def done
    @journal.answer(@id)
    @outbox.finish(@id)
  end

  private

  def write_text(last:)
    text = @text.strip
    @text = +""
    write(text, last:) unless text.empty?
  end

  def write(text, last:)
    @outbox.send_text(@id, @journal.write(@id, text, last:), text)
  end
end
