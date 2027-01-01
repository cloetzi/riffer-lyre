# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/saved_episode"

describe Lyre::State::Offers do
  let(:folder) { LearnedFolder.new }
  let(:sessions) { folder.sessions }
  let(:now) { [Time.utc(2026, 1, 2)] }
  let(:offers) { opened }

  before { SavedEpisode.start(sessions) }

  after { folder.remove }

  def opened = Lyre::State::Offers.new(sessions, sessions.offers("room"), clock: -> { now.last })

  def names(offers) = [offers.waiting, offers.made].map { |found| found.map(&:name) }

  it "has what waits and what was made, in their order, also after a restart" do
    %w[plan tea].each { |name| offers.add("a", "skill", name) }
    offers.make(offers.waiting.first)

    assert_equal([[["tea"], ["plan"]]] * 2, [names(offers), names(opened)])
  end

  it "still tells which of a kind there have been, and when they were added" do
    offers.add("a", "reminder", "tea")
    now << Time.utc(2026, 1, 3)
    offers.add("a", "skill", "plan")
    offers.finish(offers.waiting.first)

    assert_equal(
      [[["tea", "2026-01-02T00:00:00.000Z"]]] * 2,
      [offers, opened].map { |saved| saved.added("reminder").map { |offer| [offer.name, offer.recorded_at] } }
    )
  end

  it "forgets a finished one, also after a restart" do
    offers.add("a", "skill", "plan")
    offers.finish(offers.waiting.first)

    assert_equal([[[], []]] * 2, [names(offers), names(opened)])
  end

  it "has one wait again that was put back, also after a restart" do
    offers.add("a", "skill", "plan")
    offers.make(offers.waiting.first)
    offers.put_back(offers.made.first)

    assert_equal([[["plan"], []]] * 2, [names(offers), names(opened)])
  end

  it "notes when one was made" do
    offers.add("a", "skill", "plan")
    now << Time.utc(2026, 1, 3)
    offers.make(offers.waiting.first)

    assert_equal("2026-01-03T00:00:00.000Z", offers.made.first.recorded_at)
  end
end
