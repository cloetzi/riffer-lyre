# frozen_string_literal: true

class Lyre::Daemon::QuietRun
  # @dynamic id
  attr_reader :id

  def initialize(job, last_runs, router, turn, at:, log:)
    @job = job
    @last_runs = last_runs
    @router = router
    @turn = turn
    @at = at
    @log = log
    @id = "#{job.name}-#{at.to_i}"
  end

  def run
    name = @job.name
    @last_runs.start(name, @at)
    room = @router.last_room
    return note("skipped, because nobody has written on #{@job.channel} yet") unless room

    text = Lyre::Schedule::Request.quiet_text(@job, @at, @last_runs.last_told(name))
    stop_reason, answer = @turn.call(room, text)
    return note("ended without an answer: #{stop_reason}") unless stop_reason == :completed && answer
    return note("had nothing to say") if Lyre::Silence.kept?(answer)

    @router.say(@id, answer, job: name)
    @last_runs.tell(name, answer, @at)
    note("told the owner something")
  end

  def cancel = @turn.cancel

  def give_up = nil

  private

  def note(what) = @log.call("job #{@job.name}: #{what}")
end
