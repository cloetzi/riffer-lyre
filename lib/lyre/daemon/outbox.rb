# frozen_string_literal: true

class Lyre::Daemon::Outbox
  End = Data.define(:cause)

  FIRST_PAUSE = 1
  LONGEST_PAUSE = 5 * 60
  CLOSE_SECONDS = 3

  def initialize(channel, journal, room:, log:, broken:, first_pause: FIRST_PAUSE)
    @channel = channel
    @journal = journal
    @room = room
    @log = log
    @first_pause = first_pause
    @entries = Thread::Queue.new
    @closing = Thread::Queue.new
    journal.texts.each { |text| @entries << text if text.room == room }
    failed = -> (error) { broken.call("sending to a room: ended by #{error}") }
    @worker = Lyre::Worker.start(failed:) { work }
  end

  def send_text(cause, text, last:)
    @entries << @journal.write(cause, @room, text, last:)
  end

  def finish(cause)
    @entries << End.new(cause:)
  end

  def close(seconds: CLOSE_SECONDS)
    @entries.close
    @closing.close
    @worker.kill.join unless @worker.join(seconds)
  end

  private

  def work
    while (entry = @entries.pop)
      case entry
      when Lyre::State::Journal::Outgoing::Text
        return unless settled?(entry)
      else
        @journal.finish(entry.cause)
      end
    end
  end

  def settled?(text)
    pause = @first_pause
    until settle(text)
      return false if @closing.closed?

      @log.call("a text was not sent; trying again until it is") if pause == @first_pause
      @closing.pop(timeout: pause)
      pause = [pause * 2, LONGEST_PAUSE].min
    end

    true
  end

  def settle(text)
    @journal.arrive(text.id, @channel.send_text(@room, text.text, id: text.id))
    true
  rescue Lyre::Channel::NotSent
    false
  rescue Lyre::Channel::RoomGone => e
    @log.call("a text was dropped, because it can never arrive: #{e.message}")
    @journal.arrive(text.id, [])
    true
  end
end
