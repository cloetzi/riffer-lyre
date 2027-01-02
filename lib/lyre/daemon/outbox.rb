# frozen_string_literal: true

class Lyre::Daemon::Outbox
  Sending = Data.define(:text, :arrived)
  End = Data.define(:cause)

  FIRST_PAUSE = 1
  LONGEST_PAUSE = 5 * 60
  CLOSE_SECONDS = 3
  TOO_LARGE = "I couldn't send \"%s\", because it is larger than the chat app allows."

  def initialize(channel, journal, room:, log:, broken:, first_pause: FIRST_PAUSE)
    @channel = channel
    @journal = journal
    @room = room
    @log = log
    @first_pause = first_pause
    @entries = Thread::Queue.new
    @closing = Thread::Queue.new
    journal.texts.each { |text| @entries << Sending.new(text:, arrived: nil) if text.room == room }
    failed = -> (error) { broken.call("sending to a room: ended by #{error}") }
    @worker = Lyre::Worker.start(failed:) { work }
  end

  def send_text(cause, text, last:, &arrived)
    @entries << Sending.new(text: @journal.write(cause, @room, text, last:), arrived:)
  end

  def send_file(cause, bytes, filename:, caption:)
    @entries << Sending.new(text: @journal.write_file(cause, @room, bytes, filename:, caption:), arrived: nil)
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
      when Sending
        return unless settled?(entry)
      else
        @journal.finish(entry.cause)
      end
    end
  end

  def settled?(sending)
    pause = @first_pause
    until settle(sending)
      return false if @closing.closed?

      @log.call("a text was not sent; trying again until it is") if pause == @first_pause
      @closing.pop(timeout: pause)
      pause = [pause * 2, LONGEST_PAUSE].min
    end

    true
  end

  def settle(sending)
    text = sending.text
    @journal.arrive(text.id, deliver(text))
    sending.arrived&.call
    true
  rescue Lyre::Channel::NotSent
    false
  rescue Lyre::Channel::RoomGone => e
    @log.call("a text was dropped, because it can never arrive: #{e.message}")
    @journal.arrive(sending.text.id, [])
    true
  end

  def deliver(text)
    filename = text.filename
    return @channel.send_text(@room, text.text, id: text.id) unless filename

    path = @journal.file_of(text.id)
    return @channel.send_file(@room, path, filename:, caption: text.text, id: text.id) if path

    @log.call("a file was dropped, because the owner had something deleted before it arrived")
    []
  rescue Lyre::Channel::AttachmentTooLarge
    @channel.send_text(@room, format(TOO_LARGE, text.filename), id: text.id)
  end
end
