# frozen_string_literal: true

class Lyre::Daemon::Jobs
  LONGEST_WAIT = 60.0

  def initialize(timetable, last_runs, routers, quiet:, background:, clock:, log:)
    @timetable = timetable
    @last_runs = last_runs
    @routers = routers
    @quiet = quiet
    @background = background
    @clock = clock
    @log = log
    @mutex = Mutex.new
    @changed = ConditionVariable.new
    @closing = false
  end

  def start(broken:)
    failed = -> (error) { broken.call("scheduled jobs: ended by #{error}") }
    @worker = Lyre::Worker.start(failed:) { work_until_closed }
  end

  def run_due
    now = @clock.call
    @timetable.due(now).each { |job| run(job, now) }
    @quiet.let_run(now)
    @background.make_way_for(@quiet)
  end

  def seconds_to_wait
    now = @clock.call
    [@timetable.next_at(now), @quiet.next_at].compact.map { |time| time - now }.reduce(LONGEST_WAIT) do |wait, seconds|
      seconds.clamp(0.0, wait)
    end
  end

  def close
    @mutex.synchronize do
      @closing = true
      @changed.signal
    end

    @worker&.join
  end

  private

  def work_until_closed
    until @closing
      run_due
      @mutex.synchronize { @changed.wait(@mutex, seconds_to_wait) unless @closing }
    end
  end

  def run(job, now)
    name = job.name
    @last_runs.start(name, now)
    text = Lyre::Schedule::Request.text(job, now)
    started = @routers.fetch(job.channel).run("#{name}-#{now.to_i}", text, source: "job")
    @log.call("job #{name}: #{started ? "started" : "skipped, because nobody has written on #{job.channel} yet"}")
  end
end
