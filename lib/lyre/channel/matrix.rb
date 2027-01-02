# frozen_string_literal: true

class Lyre::Channel::Matrix
  ENDED = "the Matrix program ended by itself"
  FAILED = "reading from the Matrix program failed"

  def self.open(settings, folder:, env:, log:)
    new(settings.name, log:) { |position|
      Lyre::Channel::Matrix::Sidecar.start("serve", settings, folder:, env:, position:)
    }
  end

  def initialize(name, log:, &start_sidecar)
    @name = name
    @log = log
    @start_sidecar = start_sidecar
    @mutex = Mutex.new
    @waiting = {}
    @requests = 0
    @receiving = true
    @closing = false
    @ended = nil
  end

  def start(position:, broken:, moved:, &on_message)
    sidecar = @start_sidecar.call(position)
    @sidecar = sidecar
    connected = Thread::Queue.new
    failed = -> (error) { finish("#{FAILED}: #{error}", connected, broken) }
    @reader = Lyre::Worker.start(failed:) { read(sidecar, connected, broken, moved, on_message) }
    problem = connected.pop
    raise Lyre::Invalid, [problem] if problem
  end

  def send_text(room, text, id:)
    Lyre::Channel::Matrix::Parts.split(text).map.with_index { |part, number|
      Lyre::Channel::Shown.new(id: send_part(room, part, "#{id}-#{number}"), text: part)
    }
  end

  def fetch_attachment(_reference, stopped:)
    raise NotImplementedError, "the Matrix program passes on no attachments yet"
  end

  def show_typing(room, active)
    write({"command" => "typing", "room" => room, "active" => active})
  end

  def stop
    @mutex.synchronize { @receiving = false }
  end

  def close
    @closing = true
    @sidecar&.close
    @reader&.join
  end

  private

  def write(command) = @sidecar&.write(command)

  def send_part(room, text, transaction)
    answer = Thread::Queue.new
    request = @mutex.synchronize do
      raise Lyre::Channel::NotSent, @ended if @ended

      @requests += 1
      @waiting[@requests] = answer
      @requests
    end

    write({"command" => "send", "request" => request, "room" => room, "text" => text, "transaction" => transaction})
    sent = answer.pop
    sent.is_a?(String) ? sent : raise(sent)
  end

  def read(sidecar, connected, broken, moved, on_message)
    problem = ENDED
    sidecar.each_event do |event|
      case event.fetch("event")
      when "ready"
        connected << nil
      when "message"
        receive(event, on_message)
      when "position"
        @mutex.synchronize { moved.call(event.fetch("position")) if @receiving }
      when "sent"
        take_request(event.fetch("request")) << event.fetch("id")
      when "not_sent"
        refusal = event.fetch("room_gone") ? Lyre::Channel::RoomGone : Lyre::Channel::NotSent
        take_request(event.fetch("request")) << refusal.new(event.fetch("problem"))
      when "note"
        @log.call("channel #{@name}: #{event.fetch("text")}")
      else
        problem = event.fetch("problem")
      end
    end

    finish(problem, connected, broken)
  end

  def receive(event, on_message)
    message = Lyre::Channel::Message.new(
      channel: @name,
      room: event.fetch("room"),
      sender: event.fetch("sender"),
      text: event.fetch("text"),
      id: event.fetch("id"),
      sent_at: Time.at(0, event.fetch("sent_at_ms"), :millisecond),
      reply_to: event.fetch("reply_to"),
      attachments: []
    )
    @mutex.synchronize { on_message.call(message) if @receiving }
  end

  def take_request(number) = @mutex.synchronize { @waiting.fetch(number).tap { @waiting.delete(number) } }

  def finish(reason, connected, broken)
    problem = "channel #{@name}: #{reason}"
    waiting = @mutex.synchronize do
      @ended = problem
      @waiting.values
    end

    waiting.each { |answer| answer << Lyre::Channel::NotSent.new(problem) }
    connected << problem
    broken.call(problem) unless @closing
  end
end
