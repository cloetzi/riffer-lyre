# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/recorded_output"
require "tmpdir"

describe Lyre::Approvals do
  let(:dir) { Dir.mktmpdir }
  let(:question) { Lyre::OpenQuestion.new }
  let(:output) { RecordedOutput.new }
  let(:replies) { [] }

  after { FileUtils.remove_entry(dir) }

  def reply
    answers = question.delivered
    return unless answers && (words = replies.shift)

    question.allow(answers, words) || question.refuse(answers)
    nil
  end

  def approvals(unanswerable: -> { reply }, wrote: -> { false })
    saved = Lyre::State::Approvals.new(File.join(dir, "approvals.json"), Lyre::State::WriteLock.new(dir))
    Lyre::Approvals.new(saved, question, output, clock: -> { Time.at(0) }, unanswerable:, wrote:)
  end

  def tool(name = "create")
    Lyre::Mcp::AskedTool.new(identifier: "calendar__#{name}", server: "calendar", name:, patterns: [name])
  end

  def ask(approvals, name = "create", seconds: 5) = approvals.ask("Allow #{name}?", tool(name), seconds)

  def notices = output.rest.map(&:last)

  describe "#ask" do
    it "asks nothing when nobody can answer, also when the owner wrote" do
      turn = approvals(unanswerable: -> { :stopped }, wrote: -> { true })

      assert_equal([:stopped, {}, []], [ask(turn), turn.answers, notices])
    end

    it "asks nothing when the owner wrote something that the model hasn't read" do
      turn = approvals(wrote: -> { true })

      assert_equal([:overtaken, {}, []], [ask(turn), turn.answers, notices])
    end

    it "asks nothing more after a question without an answer" do
      turn = approvals
      outcomes = [ask(turn, seconds: 0), ask(turn, "delete")]

      assert_equal(
        [
          %i[timed_out timed_out],
          [
            "Allow create?",
            "I got no answer, so I did not run `calendar__create`.",
            "I got no answer, so I did not run `calendar__delete`."
          ]
        ],
        [outcomes, notices]
      )
    end

    it "asks again once the owner wrote" do
      turn = approvals
      ask(turn, seconds: 0)
      turn.owner_wrote
      replies << "yes"

      assert_equal(:allowed, ask(turn))
    end

    it "notes each answer with its tools" do
      replies.push("yes", "no", "yes")
      turn = approvals
      outcomes = [ask(turn), ask(turn, "delete"), ask(turn, "move")]

      assert_equal(
        [%i[allowed refused allowed], {allowed: %w[calendar__create calendar__move], refused: ["calendar__delete"]}],
        [outcomes, turn.answers]
      )
    end
  end

  describe "#hint_how_to_stop_asking" do
    it "says it once, about a tool that was allowed five times in a row" do
      replies.concat(["yes"] * 6)
      turns = Array.new(6) do
        turn = approvals
        ask(turn)
        notices
        turn.hint_how_to_stop_asking
        notices
      end

      hint = "You have allowed `create` 5 times in a row. To stop me asking, move it from `ask` to `allow` " \
        "under `mcp.servers.calendar.tools` in the settings."

      assert_equal([[], [], [], [], [hint], []], turns)
    end
  end
end
