# frozen_string_literal: true

class Lyre::Daemon::QuietJobs
  def initialize(timetable, last_runs, routers, clock:, log:, &start_turn)
    @timetable = timetable
    @last_runs = last_runs
    @routers = routers
    @clock = clock
    @log = log
    @start_turn = start_turn
  end

  def let_run(now)
    @let_run_at = now
  end

  def due(_now)
    now = @let_run_at
    return [] unless now

    @timetable.due(now).map do |job|
      channel = job.channel
      Lyre::Daemon::QuietRun.new(
        job,
        @last_runs,
        @routers.fetch(channel),
        @start_turn.call(channel),
        at: now,
        log: @log
      )
    end
  end

  def next_at = @timetable.next_at(@clock.call)
end
