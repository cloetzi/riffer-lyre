# frozen_string_literal: true

require "test_helper"

describe Lyre::Recall::Query do
  def query(words = "book", first_day: nil, last_day: nil)
    Lyre::Recall::Query.new(words:, first_day:, last_day:)
  end

  describe "#words" do
    it "keeps each word once, without punctuation, case and accents" do
      assert_equal(%w[cafe june], query("\"Café\", June? cafe").words)
    end
  end

  describe "#within?" do
    let(:day) { Date.new(2026, 6, 12) }

    it "takes any day when none is given" do
      assert(query.within?(Time.at(0)))
    end

    it "takes the first and the last day whole" do
      times = [
        Time.new(2026, 6, 11, 23, 59),
        Time.new(2026, 6, 12),
        Time.new(2026, 6, 12, 23, 59),
        Time.new(2026, 6, 13)
      ]

      assert_equal(
        [false, true, true, false],
        times.map { |time| query(first_day: day, last_day: day).within?(time) }
      )
    end
  end

  describe "#count" do
    it "counts the words that the text has" do
      assert_equal(2, query("book june title").count("the books of june"))
    end
  end

  describe "#match?" do
    it "refuses a text that has none of the words itself" do
      refute(query.match?("piranesi", ["the book", "piranesi"]))
    end

    it "refuses a text when a word is missing around it too" do
      refute(query("book june").match?("the book", ["the book", "in may"]))
    end

    it "takes a text when its neighbours have the other words" do
      assert(query("book june").match?("the book", ["the book", "in june"]))
    end
  end
end
