# frozen_string_literal: true

class Lyre::Schedule::Timetable
  def initialize(jobs, last_runs)
    @jobs = jobs
    @last_runs = last_runs
  end

  def due(now)
    @jobs.select { |job| Lyre::Schedule.due?(job, last_at: @last_runs.last_at(job.name), now:) }
  end

  def next_at(now) = @jobs.filter_map { |job| Lyre::Schedule.next_run(job, after: now) }.min
end
