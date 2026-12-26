# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::Learned do
  let(:root) { Dir.mktmpdir }
  let(:user) { Lyre::State::Learned::USER }
  let(:memory) { Lyre::State::Learned::MEMORY }

  before { root }

  after { FileUtils.remove_entry(root) }

  def learned
    Lyre::State::Learned.new(
      File.join(root, "learned"),
      Lyre::State::WriteLock.new(root),
      clock: -> { Time.utc(2026, 1, 2, 3, 4, 5) }
    )
  end

  def edit(before, after, file: user) = Lyre::State::Learned::Edit.new(file:, before:, after:)

  def change(*edits, max_chars: 100) = learned.change(edits, source: "model", episode: "a", max_chars:)

  def write(file, content)
    path = File.join(root, "learned", file)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  describe ".note" do
    it "names the note of an episode" do
      assert_equal("episodes/a.md", Lyre::State::Learned.note("a"))
    end
  end

  describe ".episode_of" do
    it "is nothing for a file that is no note" do
      assert_nil(Lyre::State::Learned.episode_of(user))
    end

    it "is the episode of a note" do
      assert_equal("a", Lyre::State::Learned.episode_of("episodes/a.md"))
    end
  end

  describe ".skill" do
    it "names the file of a skill" do
      assert_equal("skills/plan/SKILL.md", Lyre::State::Learned.skill("plan"))
    end
  end

  describe "#files" do
    it "names the memory files, and what there is of notes and skills" do
      %w[skills/tea/SKILL.md episodes/a.md].each { |file| change(edit(nil, "x", file:)) }

      assert_equal(%w[memory/USER.md memory/MEMORY.md jobs.yml episodes/a.md skills/tea/SKILL.md], learned.files)
    end
  end

  describe "#entries" do
    it "logs an edit by hand as the owner's, once" do
      change(edit(nil, "Likes tea"), edit(nil, "Lives in Bern"))
      write(user, "Likes coffee\n\nLives in Bern\n\nHas a cat\n")
      2.times { learned.entries(user) }

      assert_equal(
        [[1, "model", nil], [2, "owner", [edit("Likes tea", "Likes coffee"), edit(nil, "Has a cat")]]],
        learned.changes.map { |made| [made.id, made.source, (made.edits if made.source == "owner")] }
      )
    end

    it "logs nothing when only spaces or the order changed by hand" do
      change(edit(nil, "One"), edit(nil, "Two"))
      write(user, "Two\n\n\n\nOne")

      assert_equal([%w[Two One], [1]], [learned.entries(user), learned.changes.map(&:id)])
    end

    it "logs a file that was deleted by hand" do
      change(edit(nil, "One"))
      File.delete(File.join(root, "learned", user))

      assert_equal([[], [edit("One", nil)]], [learned.entries(user), learned.changes.last.edits])
    end
  end

  describe "#changes" do
    it "is empty at first" do
      assert_empty(learned.changes)
    end
  end

  describe "#change" do
    ["../profile/AGENTS.md", "skills/../../a/SKILL.md", "log.jsonl", "episodes/a.md\n"].each do |file|
      it "refuses to write to #{file.inspect}" do
        assert_equal("#{file} is not a file for what Lyre learned", change(edit(nil, "A", file:)).reason)
      end
    end

    it "does nothing when one of several edits is refused" do
      refused = change(edit(nil, "One"), edit("Two", nil, file: memory))

      assert_equal(
        ["memory/MEMORY.md does not have the text to change", [], []],
        [refused.reason, learned.entries(user), learned.changes]
      )
    end

    it "refuses to go past the limit, and keeps what is there" do
      change(edit(nil, "One"))
      refused = change(edit(nil, "Two"), max_chars: 8)

      assert_equal([true, ["One"]], [refused.reason.include?("may have 8"), learned.entries(user)])
    end

    it "makes several edits as one change, each after the one before" do
      made = change(
        edit(nil, "One"),
        edit("One", "Two"),
        edit(nil, "Note", file: "episodes/a.md"),
        edit(nil, "Skill", file: "skills/plan/SKILL.md")
      )

      assert_equal(
        [[made], ["Two"], ["Note"], ["Skill"], "2026-01-02T03:04:05.000Z"],
        [
          learned.changes,
          learned.entries(user),
          learned.entries("episodes/a.md"),
          learned.entries("skills/plan/SKILL.md"),
          made.at
        ]
      )
    end

    it "keeps an edit by hand that nobody read yet" do
      change(edit(nil, "One"))
      write(user, "One\n\nBy hand\n")
      change(edit("One", "Two"))

      assert_equal([["Two", "By hand"], %w[model owner model]], [learned.entries(user), learned.changes.map(&:source)])
    end

    it "loses nothing when two threads change the same file" do
      threads = %w[a b].map do |name|
        Thread.new { 10.times { |number| change(edit(nil, "#{name}#{number}"), max_chars: 1000) } }
      end

      threads.each(&:join)

      assert_equal([20, (1..20).to_a], [learned.entries(user).size, learned.changes.map(&:id)])
    end
  end

  describe "#undo" do
    def undo(id) = learned.undo(id, source: "owner")

    it "refuses when the text was changed later" do
      change(edit(nil, "One"))
      change(edit("One", "Two"))

      assert_equal("change 2 changed the same text later", undo(1).reason)
    end

    it "refuses when the text was changed by hand later" do
      change(edit(nil, "One"))
      write(user, "Two\n")

      assert_equal(["change 2 changed the same text later", ["Two"]], [undo(1).reason, learned.entries(user)])
    end

    it "takes a whole change back, and is a change that can be undone too" do
      change(edit(nil, "One"))
      change(edit("One", "Two"), edit(nil, "Three", file: memory))
      undone = undo(2)
      before = [learned.entries(user), learned.entries(memory)]
      undo(3)

      assert_equal(
        [2, [["One"], []], [["Two"], ["Three"]]],
        [undone.undoes, before, [learned.entries(user), learned.entries(memory)]]
      )
    end
  end
end
