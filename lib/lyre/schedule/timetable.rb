# frozen_string_literal: true

class Lyre::Schedule::Timetable
  def initialize(last_runs, &jobs)
    @last_runs = last_runs
    @jobs = jobs
  end

  def due(now)
    @jobs.call.select do |job|
      last_at = @last_runs.last_at(job.name)
      last_at && Lyre::Schedule.due?(job, last_at:, now:)
    end
  end

  def next_at(now) = @jobs.call.filter_map { |job| Lyre::Schedule.next_run(job, after: now) }.min
end
