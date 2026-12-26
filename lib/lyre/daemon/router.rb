# frozen_string_literal: true

class Lyre::Daemon::Router
  def initialize(allowed, log:, &start_actor)
    @allowed = allowed
    @log = log
    @start_actor = start_actor
    @mutex = Mutex.new
    @actors = {}
  end

  def receive(message)
    channel = message.channel
    unless @allowed.fetch(channel).include?(message.sender)
      return @log.call("channel #{channel}: ignored a message from someone who is not allowed")
    end

    actor_of(channel, message.room).post(message.text)
  end

  def close
    @actors.values.map { |actor| Thread.new { actor.close } }.each(&:join)
  end

  private

  def actor_of(channel, room)
    @mutex.synchronize { @actors[[channel, room]] ||= @start_actor.call(channel, room) }
  end
end
