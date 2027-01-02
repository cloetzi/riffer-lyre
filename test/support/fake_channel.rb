# frozen_string_literal: true

class FakeChannel
  WAIT_SECONDS = 10

  attr_reader :events, :ids, :position

  def initialize(problem: nil)
    @problem = problem
    @events = []
    @ids = []
    @started = Queue.new
    @sent = Queue.new
    @said = 0
    @refused = 0
  end

  def start(position:, broken:, moved:, &on_message)
    @position = position
    @broken = broken
    @moved = moved
    @events << :start
    raise Lyre::Invalid, [@problem] if @problem

    @on_message = on_message
    @started << true
  end

  def break_down(problem) = @broken.call(problem)

  def wait_until_started = @started.pop(timeout: WAIT_SECONDS)

  def say(
    text,
    room: "!home",
    sender: "@owner:example.org",
    id: "$#{@said += 1}",
    sent_at: Time.now,
    reply_to: nil,
    attachments: []
  )
    @on_message.call(
      Lyre::Channel::Message.new(channel: "matrix", room:, sender:, text:, id:, sent_at:, reply_to:, attachments:)
    )
  end

  def fetch_attachment(reference, stopped:)
    raise Lyre::Channel::NotFetched, "stopped" if stopped.call

    "GIF89a of #{reference}".b
  end

  def move_to(position) = @moved.call(position)

  def send_text(room, text, id:)
    raise Lyre::Channel::NotSent, "closed" if @events.include?(:close)
    raise Lyre::Channel::NotSent, "unreachable" if refused?

    @ids << id
    @sent << [room, text]
    [Lyre::Channel::Shown.new(id: "$shown-#{@ids.size}", text:)]
  end

  def send_file(room, path, filename:, caption:, id:)
    raise Lyre::Channel::NotSent, "unreachable" if refused?

    @ids << id
    @sent << [room, filename, File.binread(path), caption]
    [Lyre::Channel::Shown.new(id: "$shown-#{@ids.size}", text: filename)]
  end

  def refuse(count) = @refused = count

  def show_typing(_room, active) = @events << (active ? :typing : :typed)

  def take(count) = Array.new(count) { @sent.pop(timeout: WAIT_SECONDS) }

  def rest = Array.new(@sent.size) { @sent.pop }

  def stop = @events << :stop

  def close = @events << :close

  private

  def refused?
    @refused -= 1
    @refused >= 0
  end
end
