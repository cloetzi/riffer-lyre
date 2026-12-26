# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"

describe Lyre::SkillOffers do
  let(:folder) { LearnedFolder.new }
  let(:learned) { folder.learned }
  let(:now) { [Time.at(0)] }
  let(:skills) { Lyre::SkillOffers.new(learned, clock: -> { now.last }) }
  let(:text) { Lyre::SkillText.render("plan", "Plans\nthe week", "Steps") }
  let(:offer) do
    recorded_at = Lyre::State::Transcript.timestamp(Time.at(0))
    Lyre::State::Offer.new(episode: "a", kind: "skill", name: "plan", status: "made", recorded_at:)
  end

  after { folder.remove }

  def add_offer = folder.add(Lyre::State::Learned.offer("plan"), text)

  def saved = %i[offer skill].map { |kind| learned.entries(Lyre::State::Learned.public_send(kind, "plan")).first }

  describe "#question" do
    it "has none when the text is gone, because the owner took it back" do
      assert_nil(skills.question("plan"))
    end

    it "is Lyre's own sentence with the name and the description" do
      add_offer

      assert_equal(
        "I worked out how to do \"plan\": Plans the week\nKeep it for next time? Answer \"yes\" to keep it.",
        skills.question("plan")
      )
    end

    it "says that it is a new version" do
      add_offer
      folder.add(Lyre::State::Learned.skill("plan"), "Old")

      assert_match(/\AI worked out a better way for "plan"/, skills.question("plan"))
    end
  end

  describe "#accept" do
    it "does nothing when the text is gone" do
      assert_equal([nil, []], [skills.accept(offer), learned.changes])
    end

    it "keeps nothing after seven days" do
      add_offer
      now << Time.at((7 * 86_400) + 1)

      assert_equal([nil, [nil, nil]], [skills.accept(offer), saved])
    end

    it "says why it could not be kept" do
      add_offer
      folder.add(Lyre::State::Learned.skill("plan"), text)

      assert_equal(
        "I couldn't keep \"plan\": skills/plan/SKILL.md has this text already.",
        skills.accept(offer)
      )
    end

    it "keeps it on the seventh day" do
      add_offer
      now << Time.at(7 * 86_400)

      assert_equal(
        ["Kept. I'll use \"plan\" from our next conversation on.", [nil, text]],
        [skills.accept(offer), saved]
      )
    end

    it "replaces the version before, as one change that can be undone" do
      folder.add(Lyre::State::Learned.skill("plan"), "Old")
      add_offer
      skills.accept(offer)
      kept = saved
      learned.undo(learned.changes.last.id, source: "owner")

      assert_equal([[nil, text], [text, "Old"]], [kept, saved])
    end
  end

  describe "#decline" do
    it "does nothing when the text is gone" do
      assert_equal([nil, []], [skills.decline(offer), learned.changes])
    end

    it "removes the text" do
      add_offer

      assert_equal([nil, [nil, nil]], [skills.decline(offer), saved])
    end
  end
end
