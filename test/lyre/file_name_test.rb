# frozen_string_literal: true

require "test_helper"

describe Lyre::FileName do
  describe ".safe" do
    def safe(*names) = names.map { |name| Lyre::FileName.safe(name) }

    it "has a name for one that says nothing" do
      assert_equal(["file"] * 4, safe("", "/", "..", "-_"))
    end

    it "keeps only the last part of a path" do
      assert_equal(%w[passwd orders.csv notes.txt], safe("../../etc/passwd", "C:\\tmp\\orders.csv", "/a/./notes.txt"))
    end

    it "keeps letters of every language, and replaces what a shell, a prompt or a path could take for more" do
      assert_equal(
        ["Über_uns_2.csv", "家計.csv", "a_b.csv", "x_y_.txt", "a_b"],
        safe("U\u0308ber uns (2.csv", "家計.csv", "a\n\"]b.csv", "x\u202Ey\0.txt", "a\xFFb")
      )
    end

    it "shortens a long name and keeps its ending" do
      long = safe("#{"a" * 200}.csv", "b.#{"c" * 200}")

      assert_equal(["#{"a" * 56}.csv", "b.#{"c" * 58}"], long)
    end
  end

  describe ".numbered" do
    it "puts the number before the ending, from the second on" do
      assert_equal(
        %w[a.csv a-2.csv b-3],
        [["a.csv", 1], ["a.csv", 2], ["b", 3]].map { |each|
          Lyre::FileName.numbered(*each)
        }
      )
    end
  end
end
