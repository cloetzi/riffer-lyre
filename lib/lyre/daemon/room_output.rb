# frozen_string_literal: true

class Lyre::Daemon::RoomOutput
  def initialize(channel, room)
    @channel = channel
    @room = room
    @text = +""
  end

  def during_turn
    @channel.show_typing(@room, true)
    yield
  ensure
    @channel.show_typing(@room, false)
  end

  def text(piece)
    @text << piece
  end

  def end_text
    text = @text.strip
    @text = +""
    @channel.send_text(@room, text) unless text.empty?
  end

  def notice(line)
    @channel.send_text(@room, line)
  end
end
