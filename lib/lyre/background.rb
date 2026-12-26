# frozen_string_literal: true

class Lyre::Background
  Failure = Data.define(:count, :again_at)
  Due = Data.define(:source, :work)

  PAUSES = [60, 10 * 60, 60 * 60].freeze
  LONGEST_WAIT = 60.0
  CLOSE_SECONDS = 5

  def initialize(conversations, sources, clock:, log:)
    @conversations = conversations
    @sources = sources
    @clock = clock
    @log = log
    @mutex = Mutex.new
    @changed = ConditionVariable.new
    @busy = []
    @failures = {}
    @closing = false
    @cancelled = false
  end

  def start(broken:)
    failed = -> (error) { broken.call("background work: ended by #{error}") }
    @worker = Lyre::Worker.start(failed:) { work_until_closed }
  end

  def busy(conversation)
    @mutex.synchronize do
      @busy |= [conversation]
      cancel
    end
  end

  def idle(conversation)
    @mutex.synchronize do
      @busy -= [conversation]
      @changed.signal
    end
  end

  def make_way_for(source)
    @mutex.synchronize do
      running = @running
      cancel if running && running.source != source && source.due(@clock.call).any?
      @changed.signal
    end
  end

  def close(seconds: CLOSE_SECONDS)
    @mutex.synchronize do
      @closing = true
      cancel
      @changed.signal
    end

    worker = @worker
    worker.kill.join if worker && !worker.join(seconds)
  end

  def run_due
    while (work = take)
      run(work)
    end
  end

  def seconds_to_wait
    return if @busy.any?

    ready, paused = due
    return 0.0 if ready.any?

    times = [
      @conversations.next_quiet_at,
      *@sources.map(&:next_at),
      *paused.map { |waiting| @failures.fetch(waiting.work.id).again_at }
    ].compact
    times.map { |time| time - @clock.call }.push(LONGEST_WAIT).min.clamp(0.0..)
  end

  private

  def work_until_closed
    until @closing
      run_due
      @mutex.synchronize { @changed.wait(@mutex, seconds_to_wait) unless @closing }
    end
  end

  def cancel
    @cancelled = true
    @running&.work&.cancel
  end

  def take
    @mutex.synchronize do
      return if @closing || @busy.any?

      @conversations.close_quiet
      @cancelled = false
      @running = due.first.first
      @running&.work
    end
  end

  def due
    now = @clock.call
    @sources.flat_map { |source| source.due(now).map { |work| Due.new(source:, work:) } }.partition do |waiting|
      failure = @failures[waiting.work.id]
      failure.nil? || now >= failure.again_at
    end
  end

  def run(work)
    work.run
    @failures.delete(work.id)
  rescue StandardError => e
    note_failure(work, e) unless @cancelled
  ensure
    @mutex.synchronize { @running = nil }
  end

  def note_failure(work, error)
    @log.call("background work: #{error.class}")
    count = @failures[work.id]&.count.to_i
    if count < PAUSES.size
      @failures[work.id] = Failure.new(count: count + 1, again_at: @clock.call + PAUSES.fetch(count))
    else
      @failures.delete(work.id)
      work.give_up
    end
  end
end
