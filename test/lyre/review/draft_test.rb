# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"

describe Lyre::Review::Draft do
  let(:folder) { LearnedFolder.new }
  let(:file) { Lyre::State::Learned::USER }
  let(:draft) { Lyre::Review::Draft.new(folder.learned, "a") }

  before { folder.add(file, "Likes tea") }

  after { folder.remove }

  def edit(before, after) = Lyre::State::Learned::Edit.new(file:, before:, after:)

  def change(*edits, max_chars: 100) = draft.change(edits, source: "model", episode: "a", max_chars:)

  describe "#entries" do
    it "has what was saved and changed, without saving it" do
      change(edit(nil, "Has a dog"))

      assert_equal([["Likes tea", "Has a dog"], ["Likes tea"]], [draft.entries(file), folder.learned.entries(file)])
    end
  end

  describe "#change" do
    it "refuses what the files would refuse, and changes nothing" do
      reasons = [change(edit("Likes milk", nil)), change(edit(nil, "Has a dog"), max_chars: 12)].map(&:reason)

      assert_equal(
        [["#{file} does not have the text to change", true], []],
        [[reasons.first, reasons.last.include?("may have 12")], draft.edits]
      )
    end

    it "builds on the changes before" do
      made = [change(edit(nil, " Has a dog ")), change(edit("Has a dog", "Has two dogs"))].flat_map(&:edits)

      assert_equal([[edit(nil, "Has a dog"), edit("Has a dog", "Has two dogs")]] * 2, [made, draft.edits])
    end
  end

  describe "#show_skill" do
    it "shows a kept skill once" do
      folder.add(Lyre::State::Learned.skill("plan"), "Steps")

      assert_equal(["Steps", nil, nil], %w[plan plan tea].map { |name| draft.show_skill(name) })
    end
  end

  describe "#propose_skill" do
    it "changes nothing when the text is there already" do
      folder.add(Lyre::State::Learned.offer("plan"), "Steps")
      draft.propose_skill("plan", Lyre::State::Learned.offer("plan"), "Steps")

      assert_equal(["plan", []], [draft.proposed, draft.edits])
    end
  end

  describe "#edits" do
    it "has the note last" do
      draft.write_note("About tea.")
      change(edit("Likes tea", nil))

      assert_equal(
        [
          edit("Likes tea", nil),
          Lyre::State::Learned::Edit.new(file: "episodes/a.md", before: nil, after: "About tea.")
        ],
        draft.edits
      )
    end
  end

  describe "#dup" do
    it "keeps a copy apart, because a part that is too long is read again from there" do
      copy = draft.dup
      copy.change([edit(nil, "Has a dog")], source: "model", episode: "a", max_chars: 100)

      assert_equal([[], ["Likes tea"]], [draft.edits, draft.entries(file)])
    end
  end
end
