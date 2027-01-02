# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/reminders"

describe Lyre::Reminders::Offers do
  let(:folder) { LearnedFolder.new }
  let(:reminders) { Lyre::Reminders.new(folder.learned) }
  let(:now) { Time.utc(2027, 1, 5, 9) }
  let(:offers) { Lyre::Reminders::Offers.new(reminders, clock: -> { now }) }
  let(:at) { Time.utc(2027, 1, 7, 19) }
  let(:interview) { Reminders.build(at:, text: "How did it go?", about: "I have an interview on Thursday") }
  let(:line) { "Thursday, 7 January, 19:00: How did it go?" }

  after { folder.remove }

  def offer(reminder, episode: "a", offered_at: now)
    recorded_at = Lyre::State::Transcript.timestamp(offered_at)
    name = Lyre::Reminders::Format.dump(reminder)
    Lyre::State::Offer.new(episode:, kind: "reminder", name:, status: "waiting", recorded_at:)
  end

  def in_utc(&) = Lyre::TimeZone.use("UTC", &)

  describe "#problem" do
    let(:known) { "the owner has a reminder or an offer for that already" }
    let(:yesterday) { now - 86_400 }

    def problem(*added, reminder: interview) = in_utc { offers.problem(reminder, added, episode: "a") }

    it "is there for a time at night, which a model means for the afternoon" do
      problems = ["05:59", "06:00"].map { |clock|
        problem(reminder: interview.with(at: Time.new("2027-01-07 #{clock}:00Z")))
      }

      assert_equal([true, nil], [problems.first&.start_with?("05:59 is at night."), problems.last])
    end

    it "is there for the time of a reminder" do
      reminders.add(Reminders.build(at:, text: "Buy flowers"), episode: "a")

      assert_equal(known, problem)
    end

    it "is there for what was offered in this episode with the same words of the owner" do
      again = interview.with(at: at + 3600, about: "I have an interview on Thursday!")

      assert_equal(known, problem(offer(again, offered_at: yesterday)))
    end

    it "is there for a second offer on the same day, in whatever episode" do
      other = Reminders.build(at: at + 3600, text: "How was it?", about: "We fly to Rome")

      assert_equal(
        "something was offered today already, and Lyre offers at most one thing a day",
        problem(offer(other, episode: "b"))
      )
    end

    it "is not there for the same thing in another episode on another day" do
      assert_nil(problem(offer(interview, episode: "b", offered_at: yesterday)))
    end

    it "is not there for a habit" do
      assert_nil(problem(reminder: Reminders.build(cron: "0 19 * * *", text: "Did you run?", about: "I want to run")))
    end

    it "is not there next to other reminders" do
      reminders.add(Reminders.build(cron: "0 9 * * *", text: "Eat"), episode: "a")

      assert_nil(problem)
    end
  end

  describe "#question" do
    it "has none for a text that is no reminder any more" do
      assert_nil(offers.question("[deleted]"))
    end

    it "has none when its time has come" do
      assert_nil(offers.question(offer(interview.with(at: now)).name))
    end

    it "is Lyre's own sentence with the date, the time and the text" do
      assert_equal(
        "Shall I check in with you then? Answer \"yes\" and I will.\n#{line}",
        in_utc { offers.question(offer(interview).name) }
      )
    end

    it "is also there for a habit" do
      habit = Reminders.build(cron: "0 19 * * 0", text: "How was the week?", about: "I want to look back every week")

      assert_match(/next on Sunday, 10 January, 19:00: How was/, in_utc { offers.question(offer(habit).name) })
    end
  end

  describe "#accept" do
    def accept(reminder) = [in_utc { offers.accept(offer(reminder)) }, reminders.all.map(&:reminder)]

    it "sets nothing when the time has come meanwhile" do
      assert_equal([nil, []], accept(interview.with(at: now)))
    end

    it "sets nothing when there are as many as there may be" do
      50.times { |index| reminders.add(Reminders.build(cron: "0 9 * * *", text: "Call #{index}"), episode: "a") }

      assert_equal("I couldn't set that: there are 50 reminders already.", accept(interview).first)
    end

    it "says why it can't be set" do
      reminders.add(interview, episode: "a")

      assert_equal(["I couldn't set that: jobs.yml has this text already.", [interview]], accept(interview))
    end

    it "sets it, and says when" do
      assert_equal(
        [["I will. #{line}", [interview]], [%w[offer a]]],
        [accept(interview), folder.learned.changes.map { |change| [change.source, change.episode] }]
      )
    end
  end

  describe "#decline" do
    it "leaves nothing behind" do
      assert_equal([nil, []], [offers.decline(offer(interview)), reminders.all])
    end
  end
end
