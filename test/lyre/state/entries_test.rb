# frozen_string_literal: true

require "test_helper"
require "support/session_header"

describe Lyre::State::Entries do
  let(:updated) { Time.utc(2026, 1, 2) }
  let(:recorded_at) { "2026-01-02T03:04:05.000Z" }

  describe ".load" do
    it "returns the header that was dumped, with the time of the last change" do
      saved = Lyre::State::Entries.dump(SessionHeader.build)

      assert_equal(SessionHeader.build(updated:), Lyre::State::Entries.load(saved, updated:))
    end

    it "refuses an entry of an unknown type" do
      assert_raises_with_message(ArgumentError, "unknown entry type \"other\"") do
        Lyre::State::Entries.load({type: "other", recorded_at:}, updated:)
      end
    end

    [
      Lyre::State::Episode.new(
        id: "b",
        conversation: "room",
        previous: "a",
        fingerprint: "one",
        recorded_at: "2026-01-02T03:04:05.000Z"
      ),
      Lyre::State::Closing.new(reason: "quiet", recorded_at: "2026-01-02T03:04:05.000Z"),
      Lyre::State::Review.new(outcome: "done", lines: ["Noted: A"], recorded_at: "2026-01-02T03:04:05.000Z"),
      Lyre::State::Offer.new(
        episode: "a",
        kind: "skill",
        name: "plan",
        status: "made",
        recorded_at: "2026-01-02T03:04:05.000Z"
      ),
      Lyre::State::Line.new(text: "Stopped.", recorded_at: "2026-01-02T03:04:05.000Z"),
      Lyre::State::Withdrawal.new(ref: "$1", recorded_at: "2026-01-02T03:04:05.000Z"),
      Lyre::State::LeftOut.new(sha256: "ab12", recorded_at: "2026-01-02T03:04:05.000Z"),
      Riffer::Rig::Stores::MessageEntry.new(message: {role: "user"}, recorded_at: "2026-01-02T03:04:05.000Z"),
      Riffer::Rig::Stores::ModelEntry.new(model: "mock/other", recorded_at: "2026-01-02T03:04:05.000Z"),
      Riffer::Rig::Stores::ReasoningEntry.new(reasoning: "low", recorded_at: "2026-01-02T03:04:05.000Z"),
      Riffer::Rig::Stores::SkillEntry.new(skill: "travel", recorded_at: "2026-01-02T03:04:05.000Z")
    ].each do |entry|
      it "returns the #{entry.class.name.split("::").last} entry that was dumped" do
        assert_equal(entry, Lyre::State::Entries.load(Lyre::State::Entries.dump(entry), updated:))
      end
    end
  end
end
