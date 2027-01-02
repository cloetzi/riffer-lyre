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
    @closing = false
    @mutex = Mutex.new
  end

  def start(broken:)
    @broken = broken
    moved = -> (position) { @mutex.synchronize { move_to(position) } }
    @channel.start(position: @journal.position, broken:, moved:) do |message|
      @mutex.synchronize { receive(message) }
    end
  end

  def run(id, text, source:)
    prompt = Lyre::Prompt.new(text:, source:, ref: id, said: nil, attachments: [])
    in_last_room { |room| Lyre::State::Journal::Run.new(id:, room:, prompt:, sent_at: @clock.call) }
  end

  def say(id, text, job:)
    in_last_room { |room| Lyre::State::Journal::Saying.new(id:, room:, text:, job:) }
  end

  def last_room
    @mutex.synchronize do
      recover
      @journal.room
    end
  end

  def stop = @channel.stop

  def close
    @mutex.synchronize { @closing = true }
    @actors.values.map { |actor| Thread.new { actor.close } }.each(&:join)
    @outboxes.values.map { |outbox| Thread.new { outbox.close } }.each(&:join)
    @channel.close
  end

  private

  def in_last_room
    @mutex.synchronize do
      raise ClosedQueueError, "the channel is closed" if @closing

      recover
      room = @journal.room
      next false unless room

      cause = yield(room)
      next true if @journal.known?(cause.id)

      @journal.receive(cause)
      hand_over(cause)
      true
    end
  end

  def hand_over(cause)
    actor = actor_of(cause.room)
    output = output_for(cause)
    case cause
    when Lyre::State::Journal::Run
      actor.post(cause.prompt, output)
    else
      actor.say(cause.text, output, job: cause.job)
    end
  end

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
    forbidden, open = @journal.entries.partition { |entry| forbidden?(entry.cause) }
    forbidden.each { |entry| @journal.finish(entry.cause.id) }
    @journal.texts.map(&:room).uniq.each { |room| outbox_of(room) }
    answered, unanswered = open.partition(&:answered)
    answered.each { |entry| outbox_of(entry.cause.room).finish(entry.cause.id) }
    unanswered.group_by(&:turn).each_value { |entries| resume(entries) }
  end

  def forbidden?(cause) = cause.is_a?(Lyre::Channel::Message) && !@allowed.include?(cause.sender)

  def resume(entries)
    cause = entries.fetch(0).cause
    prompts = entries.flat_map(&:prompts)
    if prompts.any?
      actor_of(cause.room).resume(prompts, entries.map { |entry| output_for(entry.cause) })
    elsif cause.is_a?(Lyre::Channel::Message)
      admit(cause)
    elsif cause.is_a?(Lyre::State::Journal::Run) && old?(cause)
      @log.call("a turn that waited since before the start was skipped, because it is more than 15 minutes old")
      @journal.finish(cause.id)
    else
      hand_over(cause)
    end
  end

  def old?(cause) = @clock.call - cause.sent_at > OLDEST_SECONDS

  def admit(message)
    if old?(message)
      @skipped << message
    else
      actor_of(message.room).post(prompt_of(message), output_for(message))
    end
  end

  def prompt_of(message)
    said = message.text
    reply_to = message.reply_to
    piece = @journal.piece_of(reply_to, message.room) if reply_to
    attachments = message.attachments
    content = Lyre::Placeholder.add(said, attachments.map(&:kind))
    text = piece ? "[In reply to: \"#{piece}\"]\n#{content}" : content
    Lyre::TimeStamp.owner_prompt(said, text:, sent_at: message.sent_at, ref: message.id, attachments:)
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

  def output_for(cause)
    room = cause.room
    Lyre::Daemon::RoomOutput.new(
      @channel,
      @journal,
      outbox_of(room),
      room:,
      id: cause.id,
      only_answer: cause.is_a?(Lyre::State::Journal::Run)
    )
  end

  def outbox_of(room)
    @outboxes[room] ||= Lyre::Daemon::Outbox.new(@channel, @journal, room:, log: @log, broken: @broken)
  end

  def actor_of(room) = @actors[room] ||= @start_actor.call(room, @broken)
end
