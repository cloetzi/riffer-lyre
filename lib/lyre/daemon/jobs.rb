# frozen_string_literal: true

class Lyre::Daemon::Jobs
  LONGEST_WAIT = 15.0

  def initialize(names, timetable, last_runs, routers, reminders:, quiet:, background:, clock:, log:)
    @names = names
    @timetable = timetable
    @last_runs = last_runs
    @routers = routers
    @reminders = reminders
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
    @reminders.read
    @last_runs.watch(@names + @reminders.names, now)
    @timetable.due(now).each { |job| run(job, now) }
    @reminders.run_due(now)
    @quiet.let_run(now)
    @background.make_way_for(@quiet)
  end

  def seconds_to_wait
    now = @clock.call
    times = [@timetable.next_at(now), @reminders.next_at(now), @quiet.next_at].compact
    [times.map { |time| time - now }.push(LONGEST_WAIT).min, 0.0].max.to_f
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
      seconds = tick
      @mutex.synchronize { @changed.wait(@mutex, seconds) unless @closing }
    end
  end

  def tick
    run_due
    seconds_to_wait
  rescue Errno::ETIMEDOUT
    @log.call("scheduled jobs: the state folder is busy; trying again in #{LONGEST_WAIT.to_i} seconds")
    LONGEST_WAIT
  end

  def run(job, now)
    name = job.name
    @last_runs.start(name, now)
    text = Lyre::Schedule::Request.text(name, job.prompt, now)
    started = @routers.fetch(job.channel).run("#{name}-#{now.to_i}", text, source: "job")
    @log.call("job #{name}: #{started ? "started" : "skipped, because nobody has written on #{job.channel} yet"}")
  end
end
