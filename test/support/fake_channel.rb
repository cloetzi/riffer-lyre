# frozen_string_literal: true

class FakeChannel
  WAIT_SECONDS = 10

  attr_reader :events

  def initialize(name: "matrix", problem: nil)
    @name = name
    @problem = problem
    @events = []
    @started = Queue.new
    @sent = Queue.new
  end

  def start(broken:, &on_message)
    @broken = broken
    @events << :start
    raise Lyre::Invalid, [@problem] if @problem

    @on_message = on_message
    @started << true
  end

  def break_down(problem) = @broken.call(problem)

  def wait_until_started = @started.pop(timeout: WAIT_SECONDS)

  def say(text, room: "!home", sender: "@owner:example.org")
    @on_message.call(
      Lyre::Channel::Message.new(channel: @name, room:, sender:, text:, id: "$1", sent_at: Time.at(0))
    )
  end

  def send_text(room, text)
    raise IOError, "closed" if @events.include?(:close)

    @sent << [room, text]
  end

  def show_typing(_room, active) = @events << (active ? :typing : :typed)

  def take(count) = Array.new(count) { @sent.pop(timeout: WAIT_SECONDS) }

  def rest = Array.new(@sent.size) { @sent.pop }

  def stop = @events << :stop

  def close = @events << :close
end
