# frozen_string_literal: true

require "test_helper"

describe Lyre::State::Learned::Undo do
  def edit(before, after, file: "memory/USER.md") = Lyre::State::Learned::Edit.new(file:, before:, after:)

  def change(id, *edits, undoes: nil)
    Lyre::State::Learned::Change.new(id:, at: "", source: "model", episode: nil, undoes:, edits:)
  end

  describe ".refusal" do
    def refusal(id, *changes) = Lyre::State::Learned::Undo.refusal(changes, id)

    it "refuses a change that does not exist" do
      assert_equal("there is no change 2", refusal(2, change(1, edit(nil, "A"))))
    end

    [["[deleted]", "A"], ["A", "[deleted]"]].each do |before, after|
      it "refuses a change from #{before} to #{after}, because the text is gone" do
        assert_equal("the text of change 1 was deleted", refusal(1, change(1, edit(before, after))))
      end
    end

    it "refuses a change that was undone" do
      assert_equal(
        "change 1 was undone by change 2",
        refusal(1, change(1, edit(nil, "A")), change(2, edit("A", nil), undoes: 1))
      )
    end

    [[%w[A B], "replaced"], [["A", nil], "removed"]].each do |(before, after), what|
      it "refuses a change whose text was #{what} later" do
        assert_equal(
          "change 3 changed the same text later",
          refusal(1, change(1, edit(nil, "A")), change(2, edit(nil, "Z")), change(3, edit(before, after)))
        )
      end
    end

    it "refuses to bring back a text that was added again later" do
      assert_equal(
        "change 2 changed the same text later",
        refusal(1, change(1, edit("A", nil)), change(2, edit(nil, "A")))
      )
    end

    it "allows it when the later change was undone" do
      changes = [change(1, edit(nil, "A")), change(2, edit("A", "B")), change(3, edit("B", "A"), undoes: 2)]

      assert_nil(refusal(1, *changes))
    end

    it "allows it again when the undo was undone" do
      changes = [change(1, edit(nil, "A")), change(2, edit("A", nil), undoes: 1), change(3, edit(nil, "A"), undoes: 2)]

      assert_nil(refusal(1, *changes))
    end

    it "allows it when later changes touched other texts, or the same text elsewhere" do
      changes = [change(1, edit(nil, "A")), change(2, edit("B", "C")), change(3, edit("A", nil, file: "episodes/a.md"))]

      assert_nil(refusal(1, *changes))
    end
  end

  describe ".edits" do
    it "takes the edits back from the last to the first" do
      assert_equal(
        [edit("B", nil), edit("A", "Z")],
        Lyre::State::Learned::Undo.edits([edit("Z", "A"), edit(nil, "B")])
      )
    end
  end
end
