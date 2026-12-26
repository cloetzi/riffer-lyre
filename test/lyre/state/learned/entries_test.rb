# frozen_string_literal: true

require "test_helper"

describe Lyre::State::Learned::Entries do
  let(:memory) { "memory/USER.md" }
  let(:jobs) { "jobs.yml" }
  let(:note) { "episodes/a.md" }

  def edit(before, after, file: memory) = Lyre::State::Learned::Edit.new(file:, before:, after:)

  describe ".parse" do
    it "splits a memory file at its blank lines, and leaves out what stands there twice" do
      content = "Likes tea\nand coffee\n\n \n\nLives in Bern\r\n\r\nLives in Bern\n"

      assert_equal(["Likes tea\nand coffee", "Lives in Bern"], Lyre::State::Learned::Entries.parse(memory, content))
    end

    it "keeps any other file in one piece" do
      assert_equal(["One\n\nTwo"], Lyre::State::Learned::Entries.parse(note, "One\n\nTwo\n"))
    end

    it "splits the reminders at each item of the list" do
      content = "- at: x\n  text: \"- y\"\n\n- at: z\n"

      assert_equal(["- at: x\n  text: \"- y\"", "- at: z"], Lyre::State::Learned::Entries.parse(jobs, content))
    end

    it "finds nothing in an empty file" do
      assert_empty(Lyre::State::Learned::Entries.parse(note, " \n"))
    end
  end

  describe ".render" do
    it "is empty without entries" do
      assert_equal("", Lyre::State::Learned::Entries.render(memory, []))
    end

    it "separates the entries by blank lines" do
      assert_equal("One\n\nTwo\n", Lyre::State::Learned::Entries.render(memory, %w[One Two]))
    end

    it "puts the reminders below each other, as one YAML list" do
      assert_equal("- a: 1\n- b: 2\n", Lyre::State::Learned::Entries.render(jobs, ["- a: 1", "- b: 2"]))
    end
  end

  describe ".differences" do
    it "pairs what is gone with what is new" do
      assert_equal(
        [edit("A", "X"), edit("B", nil)],
        Lyre::State::Learned::Entries.differences(memory, %w[A B C], %w[C X])
      )
    end
  end

  describe ".tidy" do
    it "keeps a removal" do
      assert_equal(edit("A", nil), Lyre::State::Learned::Entries.tidy(edit("A", nil)))
    end

    it "makes one entry of a text with blank lines and broken letters" do
      assert_equal(edit(nil, "One\nTwo\uFFFD"), Lyre::State::Learned::Entries.tidy(edit(nil, " One\n\nTwo\xFF\n")))
    end

    it "keeps the blank lines of any other file" do
      assert_equal(
        edit(nil, "One\n\nTwo", file: note),
        Lyre::State::Learned::Entries.tidy(edit(nil, "One\n\nTwo\n", file: note))
      )
    end
  end

  describe ".apply" do
    def apply(entries, edit)
      result = Lyre::State::Learned::Entries.apply(entries, edit)
      result.is_a?(Array) ? result : result.reason
    end

    it "refuses an empty text" do
      assert_equal("the text for memory/USER.md is empty", apply(["A"], edit("A", "")))
    end

    it "refuses a text that is there already" do
      assert_equal("memory/USER.md has this text already", apply(%w[A B], edit("A", "B")))
    end

    it "refuses a text that differs only in case and punctuation from another entry" do
      assert_equal(
        "memory/USER.md has this text already",
        apply(["Likes tea, not milk."], edit(nil, "likes tea not milk"))
      )
    end

    it "adds a job whose time differs only in punctuation from another one" do
      jobs = ["- cron: 0 9 * * 1-5", "- cron: 0 9 * * 1,5"]

      assert_equal(jobs, apply(jobs.first(1), edit(nil, jobs.last, file: Lyre::State::Learned::JOBS)))
    end

    it "refuses to replace an entry with itself" do
      assert_equal("memory/USER.md has this text already", apply(["A"], edit("A", "A")))
    end

    it "corrects the case and punctuation of an entry" do
      assert_equal(["Likes tea."], apply(["likes tea"], edit("likes tea", "Likes tea.")))
    end

    it "refuses to add to a file that holds one text" do
      assert_equal("episodes/a.md has another text already", apply(["A"], edit(nil, "B", file: note)))
    end

    it "writes a file that holds one text" do
      assert_equal(["A"], apply([], edit(nil, "A", file: note)))
    end

    it "adds an entry at the end" do
      assert_equal(%w[A B], apply(["A"], edit(nil, "B")))
    end

    it "refuses to change a text that is not there" do
      assert_equal("memory/USER.md does not have the text to change", apply(["A"], edit("B", "C")))
    end

    it "replaces an entry in its place" do
      assert_equal(%w[A X C], apply(%w[A B C], edit("B", "X")))
    end

    it "removes an entry" do
      assert_equal(%w[A C], apply(%w[A B C], edit("B", nil)))
    end
  end

  describe ".apply_all" do
    def apply_all(*edits, max_chars: 100)
      Lyre::State::Learned::Entries.apply_all({memory => ["A"], note => []}, edits, max_chars:)
    end

    it "refuses all edits when one is refused" do
      assert_equal("#{memory} does not have the text to change", apply_all(edit(nil, "B"), edit("C", nil)).reason)
    end

    it "refuses edits that go past the limit together" do
      assert_includes(apply_all(edit(nil, "B"), edit(nil, "C"), max_chars: 5).reason, "may have 5")
    end

    it "makes each edit on the result of the one before" do
      made = apply_all(edit(nil, "B"), edit("B", "C"), edit(nil, "About A.", file: note))

      assert_equal({memory => %w[A C], note => ["About A."]}, made)
    end
  end

  describe ".over_limit" do
    def over_limit(before, after, max_chars, file: memory)
      Lyre::State::Learned::Entries.over_limit(file, before, after, max_chars)
    end

    it "has no limit when none is given" do
      assert_nil(over_limit([], ["long"], nil))
    end

    it "has no limit for a note" do
      assert_nil(over_limit([], ["long"], 1, file: note))
    end

    it "allows a file that is exactly full" do
      assert_nil(over_limit([], ["1234"], 5))
    end

    it "allows a file that is too long to get shorter" do
      assert_nil(over_limit(%w[1234 5678], ["1234"], 1))
    end

    it "refuses more than the limit and says how much there is" do
      assert_equal(
        "memory/USER.md would have 5 characters, and may have 4; it has 3 now, " \
          "so shorten or remove something in it first",
        over_limit(["12"], ["1234"], 4).reason
      )
    end
  end
end
