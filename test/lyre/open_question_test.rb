# frozen_string_literal: true

require "test_helper"
require "support/recorded_output"

describe Lyre::OpenQuestion do
  let(:question) { Lyre::OpenQuestion.new }
  let(:output) { RecordedOutput.new }
  let(:calls) { [] }

  def answers(name = "first")
    Lyre::OpenQuestion::Answers.new(
      yes: lambda do
        calls << "#{name}: yes"
        "Done."
      end,
      no: -> { note("#{name}: no") },
      dropped: -> { note("#{name}: dropped") }
    )
  end

  def note(call)
    calls << call
    nil
  end

  def ask(name = "first") = answers(name).tap { |answers| question.ask("Sure?", answers, output) }

  def ask_undelivered
    unreachable = RecordedOutput.new
    unreachable.define_singleton_method(:notice) { |_line, &arrived| @arrived = arrived }
    unreachable.define_singleton_method(:arrive) { @arrived.call }
    question.ask("Sure?", answers, unreachable)
    unreachable
  end

  def failure_of
    yield
  rescue IOError => e
    e.message
  end

  def answer(words, to: question.delivered, again: false) = question.answer(to, words, again:)

  describe "#delivered" do
    it "is nothing before a question was asked" do
      assert_equal([false, nil], [question.open?, question.delivered])
    end

    it "is nothing until the text has arrived" do
      late = ask_undelivered
      before = question.delivered
      late.arrive

      assert_equal([nil, false], [before, question.delivered.nil?])
    end

    it "is nothing when the text of a dropped question arrives" do
      late = ask_undelivered
      question.drop
      late.arrive

      assert_nil(question.delivered)
    end
  end

  describe "#ask" do
    it "writes the text" do
      ask

      assert_equal([[[:notice, "Sure?"]], true], [output.rest, question.open?])
    end

    it "drops the open question, so that a yes to it does nothing" do
      first = ask
      ask("second")

      assert_equal([nil, ["first: dropped"]], [answer("yes", to: first), calls])
    end

    it "asks nothing when the text can't be written" do
      output.define_singleton_method(:notice) { |_line| raise IOError, "gone" }

      assert_equal(["gone", false], [failure_of { ask }, question.open?])
    end
  end

  describe "#wait" do
    def wait(seconds: RecordedOutput::WAIT_SECONDS, ended: nil)
      question.wait("Sure?", output, seconds:) do
        yield if block_given?
        ended
      end
    end

    it "asks nothing when the text can't be written" do
      output.define_singleton_method(:notice) { |_line| raise IOError, "gone" }

      assert_equal(["gone", false], [failure_of { wait }, question.open?])
    end

    it "is over at once when no answer can come" do
      assert_equal([:unattended, false], [wait(ended: :unattended), question.open?])
    end

    it "is over when nobody answers in time" do
      assert_equal([:timed_out, false], [wait(seconds: 0), question.open?])
    end

    it "takes an answer that came as the time ran out" do
      assert_equal(:allowed, wait(seconds: 0) { question.allow(question.delivered, "yes") })
    end

    it "takes no answer for a question that was stopped" do
      assert_equal(:stopped, wait(ended: :stopped) { question.allow(question.delivered, "yes") })
    end

    it "goes on with the answer of another thread" do
      waiting = Thread.new { wait }
      output.take(1)

      assert_equal([true, :allowed], [question.allow(question.delivered, "Yes!"), waiting.value])
    end
  end

  describe "#allow" do
    it "is no answer when nobody waits for the question" do
      ask

      assert_equal([false, true], [question.allow(question.delivered, "yes"), question.open?])
    end

    it "takes only a yes" do
      allowed = nil
      question.wait("Sure?", output, seconds: 0) do
        allowed = question.allow(question.delivered, "yes, but later")
        nil
      end

      refute(allowed)
    end

    it "takes no yes that came before the text, or after the wait" do
      allowed = []
      delivered = nil
      question.wait("Sure?", output, seconds: 0) do
        delivered = question.delivered
        allowed << question.allow(nil, "yes")
        nil
      end

      assert_equal([false, false], [*allowed, question.allow(delivered, "yes")])
    end
  end

  describe "#refuse" do
    it "ends the wait" do
      outcome = question.wait("Sure?", output, seconds: 0) do
        question.refuse(question.delivered)
        nil
      end

      assert_equal(:refused, outcome)
    end
  end

  describe "#reopen" do
    it "takes the text for delivered" do
      question.reopen(answers)

      assert_equal("Done.", answer("yes"))
    end
  end

  describe "#answer" do
    it "leaves the question open for a message that came before its text" do
      late = ask_undelivered
      early = question.delivered
      late.arrive

      assert_equal([nil, true, []], [answer("yes", to: early), question.open?, calls])
    end

    ["yes", " *Yes!* ", "\u{1F44D} YES."].each do |words|
      it "takes #{words.inspect} for a yes, once" do
        first = ask

        assert_equal(
          ["Done.", nil, ["first: yes"]],
          [answer(words, to: first), answer(words, to: first), calls]
        )
      end
    end

    it "leaves a question open that the yes itself asked" do
      question.ask("Sure?", answers.with(yes: -> { ask("second") && nil }), output)

      assert_equal([nil, true], [answer("yes"), question.open?])
    end

    it "does again what failed after a yes, when the owner asks for it again" do
      results = [-> { raise IOError, "gone" }, -> { "Done." }]
      failing = answers.with(yes: -> { results.shift.call })
      question.ask("Sure?", failing, output)

      assert_equal(
        ["gone", "Done.", false],
        [failure_of { answer("yes") }, answer("retry", again: true), question.open?]
      )
    end

    ["no", "yes, but not all", "\u{1F44D}", "What is the weather?"].each do |words|
      it "takes #{words.inspect} for a no" do
        first = ask

        assert_equal([nil, nil, ["first: no"]], [answer(words, to: first), answer("yes", to: first), calls])
      end
    end

    it "takes the repetition of something else for a no" do
      ask

      assert_equal([nil, ["first: no"]], [answer("retry", again: true), calls])
    end

    it "takes another message after a yes that failed for a no" do
      question.ask("Sure?", answers.with(yes: -> { raise IOError, "gone" }), output)

      assert_equal(
        ["gone", nil, ["first: no"]],
        [failure_of { answer("yes") }, answer("What now?"), calls]
      )
    end
  end

  describe "#decline" do
    it "takes it for a no, once" do
      ask
      2.times { question.decline }

      assert_equal([["first: no"], false], [calls, question.open?])
    end
  end

  describe "#drop" do
    it "drops the question, once" do
      ask
      2.times { question.drop }

      assert_equal([["first: dropped"], false], [calls, question.open?])
    end
  end
end
