# frozen_string_literal: true

class Lyre::Approvals
  # @dynamic answers
  attr_reader :answers

  def initialize(saved, question, output, clock:, unanswerable:, wrote:)
    @saved = saved
    @question = question
    @output = output
    @clock = clock
    @unanswerable = unanswerable
    @wrote = wrote
    @answers = {}
    @allowed = []
    @silent = false
  end

  def ask(text, tool, seconds)
    outcome = outcome_of(text, seconds)
    case outcome
    when :allowed, :refused, :timed_out
      record(outcome, tool)
    end

    if outcome == :timed_out
      @silent = true
      @output.notice("I got no answer, so I did not run `#{tool.identifier}`.")
    end

    outcome
  end

  def owner_wrote
    @silent = false
  end

  def hint_how_to_stop_asking
    due = @allowed.select { |tool| @saved.hint_due?(tool.server, tool.name) }
    times = Lyre::State::Approvals::HINT_AFTER
    due.each { |tool| @output.notice(Lyre::Mcp::ApprovalQuestion.hint(tool, times:)) }
  end

  private

  def outcome_of(text, seconds)
    ended = @unanswerable.call
    return ended if ended
    return :overtaken if @wrote.call
    return :timed_out if @silent

    @question.wait(text, @output, seconds:, &@unanswerable)
  end

  def record(outcome, tool)
    @answers[outcome] = [*@answers[outcome], tool.identifier]
    @saved.note(tool.server, tool.name, outcome, @clock.call)
    @allowed |= [tool] if outcome == :allowed
  end
end
