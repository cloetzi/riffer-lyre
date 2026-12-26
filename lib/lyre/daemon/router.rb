# frozen_string_literal: true

class Lyre::Daemon::Router
  OLDEST_SECONDS = 15 * 60

  def initialize(channel, journal, allowed:, clock:, log:, &start_actor)
    @channel = channel
    @journal = journal
    @allowed = allowed
    @clock = clock
    @log = log
    @start_actor = start_actor
    @actors = {}
    @outboxes = {}
    @skipped = []
    @recovered = false
  end

  def start(broken:)
    @broken = broken
    moved = -> (position) { move_to(position) }
    @channel.start(position: @journal.position, broken:, moved:) { |message| receive(message) }
  end

  def stop = @channel.stop

  def close
    @actors.values.map { |actor| Thread.new { actor.close } }.each(&:join)
    @outboxes.values.map { |outbox| Thread.new { outbox.close } }.each(&:join)
    @channel.close
  end

  private

  def receive(message)
    recover
    unless @allowed.include?(message.sender)
      return @log.call("channel #{message.channel}: ignored a message from someone who is not allowed")
    end

    return if @journal.known?(message.id)

    @journal.receive(message)
    admit(message)
  end

  def move_to(position)
    recover
    @skipped.group_by(&:room).each_value { |messages| tell_skipped(messages) }
    @skipped = []
    @journal.move_to(position)
  end

  def recover
    return if @recovered

    @recovered = true
    @journal.entries.each do |entry|
      message = entry.message
      if !@allowed.include?(message.sender)
        @journal.finish(message.id)
      elsif entry.prompt || entry.texts.any? || entry.answered
        actor_of(message.room).resume(entry.prompt, output_for(message))
      else
        admit(message)
      end
    end
  end

  def admit(message)
    if @clock.call - message.sent_at > OLDEST_SECONDS
      @skipped << message
    else
      prompt = Lyre::Prompt.new(text: message.text, source: "owner", ref: message.id, said: nil)
      actor_of(message.room).post(prompt, output_for(message))
    end
  end

  def tell_skipped(messages)
    newest = messages.fetch(-1)
    messages[...-1].to_a.each { |message| @journal.finish(message.id) }
    count = messages.size
    skipped = count == 1 ? "a message that was" : "#{count} messages that were"
    actor_of(newest.room).tell(
      "I was away and skipped #{skipped} more than 15 minutes old. Please send again what still matters.",
      output_for(newest)
    )
  end

  def output_for(message)
    room = message.room
    Lyre::Daemon::RoomOutput.new(@channel, @journal, outbox_of(room), room:, id: message.id)
  end

  def outbox_of(room)
    @outboxes[room] ||= Lyre::Daemon::Outbox.new(@channel, @journal, room:, log: @log, broken: @broken)
  end

  def actor_of(room) = @actors[room] ||= @start_actor.call(room, @broken)
end
