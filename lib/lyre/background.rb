# frozen_string_literal: true

class Lyre::Background
  Failure = Data.define(:count, :again_at)
  Due = Data.define(:source, :work)

  PAUSES = [60, 10 * 60, 60 * 60].freeze
  LONGEST_WAIT = 60.0
  CLOSE_SECONDS = 5
  SETTLE_SECONDS = 60

  def initialize(conversations, sources, clock:, log:, settle_seconds: SETTLE_SECONDS)
    @conversations = conversations
    @sources = sources
    @clock = clock
    @log = log
    @settle_seconds = settle_seconds
    @mutex = Mutex.new
    @changed = ConditionVariable.new
    @settled = ConditionVariable.new
    @busy = []
    @started_at = 0.0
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
      cancel unless awaited_runs?(conversation)
      @settled.broadcast
    end
  end

  def settle(conversation, stopped:)
    @mutex.synchronize do
      began = seconds_now
      @settling = conversation if @busy == [conversation]
      @changed.signal
      while unsettled?(conversation) && !stopped.call
        seconds = (awaited_runs?(conversation) ? @started_at : began) + @settle_seconds - seconds_now
        break unless seconds.positive?

        @settled.wait(@mutex, seconds)
      end

      cancel if awaited_runs?(conversation)
      @settling = nil if @settling == conversation
    end
  end

  def recheck = @mutex.synchronize { @settled.broadcast }

  def idle(conversation)
    @mutex.synchronize do
      @busy -= [conversation]
      @changed.signal
    end
  end

  def make_way_for(source)
    @mutex.synchronize do
      running = @running
      cancel if @busy.empty? && running && running.source != source && source.due(@clock.call).any?
      @changed.signal
    end
  end

  def close(seconds: CLOSE_SECONDS)
    @mutex.synchronize do
      @closing = true
      cancel
      @changed.signal
      @settled.broadcast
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
    return 0.0 if startable.any?
    return if @busy.any?

    _, paused = due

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
      return if @closing

      @conversations.close_quiet if @busy.empty?
      @cancelled = false
      @started_at = seconds_now
      @running = startable.first
      @running&.work
    end
  end

  def startable
    ready, = due
    return ready if @busy.empty?

    conversation = @settling
    return [] unless conversation && @busy == [conversation]

    ready.select { |waiting| awaited_by?(conversation, waiting.work) }
  end

  def unsettled?(conversation)
    return false if @closing || @settling != conversation || @busy != [conversation]

    awaited_runs?(conversation) || startable.any?
  end

  def awaited_runs?(conversation)
    running = @running
    running ? awaited_by?(conversation, running.work) : false
  end

  def awaited_by?(conversation, work) = work.id == @conversations.awaited(conversation)&.id

  def seconds_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def due
    time = @clock.call
    @sources.flat_map { |source| source.due(time).map { |work| Due.new(source:, work:) } }.partition do |waiting|
      failure = @failures[waiting.work.id]
      failure.nil? || time >= failure.again_at
    end
  end

  def run(work)
    work.run
    @failures.delete(work.id)
  rescue StandardError => e
    note_failure(work, e) unless @cancelled
  ensure
    @mutex.synchronize do
      @running = nil
      @settled.broadcast
    end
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
