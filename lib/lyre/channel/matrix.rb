# frozen_string_literal: true

class Lyre::Channel::Matrix
  ENDED = "the Matrix program ended by itself"
  FAILED = "reading from the Matrix program failed"
  STOPPED = "the attachment was not waited for"
  STOP_CHECK_SECONDS = 0.1
  SEND_REFUSALS = {
    "later" => Lyre::Channel::NotSent,
    "gone" => Lyre::Channel::RoomGone,
    "too_large" => Lyre::Channel::AttachmentTooLarge
  }.freeze
  REFUSALS = {
    "later" => Lyre::Channel::NotFetched,
    "gone" => Lyre::Channel::AttachmentGone,
    "too_large" => Lyre::Channel::AttachmentTooLarge
  }.freeze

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

  def send_file(room, path, filename:, caption:, id:)
    file = {"path" => path, "filename" => filename, "caption" => (caption unless caption.empty?)}
    shown = send_to(room, {"command" => "send_file", "file" => file, "transaction" => "#{id}-0"})
    [Lyre::Channel::Shown.new(id: shown, text: Lyre::Placeholder.add_file(caption, filename))]
  end

  def fetch_attachment(reference, stopped:)
    answer = Thread::Queue.new
    request = open_request(answer, Lyre::Channel::NotFetched)
    write(
      {
        "command" => "fetch",
        "request" => request,
        "reference" => reference,
        "max_bytes" => Lyre::Attachments::MAX_BYTES
      }
    )
    file = wait_for_file(request, answer, stopped)
    raise file unless file.is_a?(String)

    File.binread(file).tap { File.delete(file) }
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
    send_to(room, {"command" => "send", "text" => text, "transaction" => transaction})
  end

  def send_to(room, command)
    answer = Thread::Queue.new
    request = open_request(answer, Lyre::Channel::NotSent)
    write({**command, "request" => request, "room" => room})
    sent = answer.pop || Lyre::Channel::NotSent.new(@ended)
    sent.is_a?(String) ? sent : raise(sent)
  end

  def open_request(answer, refusal)
    @mutex.synchronize do
      raise refusal, @ended if @ended

      @requests += 1
      @waiting[@requests] = answer
      @requests
    end
  end

  def wait_for_file(request, answer, stopped)
    until answer.closed? || stopped.call
      file = answer.pop(timeout: STOP_CHECK_SECONDS)
      return file if file
    end

    taken = take_request(request).nil?
    (answer.pop if taken) || Lyre::Channel::NotFetched.new(@ended || STOPPED)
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
        answer(event, event.fetch("id"))
      when "not_sent"
        refusal = SEND_REFUSALS.fetch(event.fetch("reason"))
        answer(event, refusal.new(event.fetch("problem")))
      when "fetched"
        file = event.fetch("file")
        answer(event, file) || File.delete(file)
      when "not_fetched"
        refusal = REFUSALS.fetch(event.fetch("reason"))
        answer(event, refusal.new(event.fetch("problem")))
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
      attachments: event.fetch("attachments").map { |attachment| read_attachment(attachment) }
    )
    @mutex.synchronize { on_message.call(message) if @receiving }
  end

  def read_attachment(attachment)
    filename = attachment.fetch("filename")
    Lyre::Attachment.new(
      kind: attachment.fetch("kind"),
      media_type: attachment.fetch("media_type"),
      size: attachment.fetch("size"),
      filename: (Lyre::FileName.safe(filename) if filename),
      reference: attachment.fetch("reference"),
      sha256: nil
    )
  end

  def answer(event, result) = take_request(event.fetch("request"))&.tap { |waiting| waiting << result }

  def take_request(number) = @mutex.synchronize { @waiting.delete(number) }

  def finish(reason, connected, broken)
    problem = "channel #{@name}: #{reason}"
    waiting = @mutex.synchronize do
      @ended = problem
      @waiting.values
    end

    waiting.each(&:close)
    connected << problem
    broken.call(problem) unless @closing
  end
end
