# frozen_string_literal: true

require "test_helper"
require "support/saved_messages"

describe Lyre::Recall do
  def owner(text) = SavedMessages.build("owner", text)

  def model(text) = SavedMessages.build("model", text)

  def search(words, *episodes, first_day: nil, max_results: 8)
    query = Lyre::Recall::Query.new(words:, first_day:, last_day: nil)
    Lyre::Recall
      .search(episodes.lazy, query, max_results:)
      .map { |find| find.lines(chomp: true).map { |line| line.split("] ", 2).last } }
  end

  describe ".search" do
    it "leaves out a message outside the days" do
      assert_empty(search("book", [owner("The book")], first_day: Date.new(2026, 6, 14)))
    end

    it "gives a find with the messages before and after it" do
      episode = [owner("Hi"), model("Hello"), owner("Which book?"), model("Piranesi"), owner("Thanks")]

      assert_equal([["You: Hello", "Owner: Which book?", "You: Piranesi"]], search("book", episode))
    end

    it "starts each line with the time" do
      query = Lyre::Recall::Query.new(words: "book", first_day: nil, last_day: nil)

      assert_equal(
        [Lyre::TimeStamp.add("Owner: The book", Time.utc(2026, 6, 12, 18, 15))],
        Lyre::Recall.search([[owner("The book")]].lazy, query, max_results: 1)
      )
    end

    it "gives a message once when its neighbour has the words too" do
      assert_equal(
        [["Owner: Which book?", "You: This book"]],
        search("book", [owner("Which book?"), model("This book")])
      )
    end

    it "gives the newest finds first, across episodes" do
      newer = [owner("Book 2"), model("a"), model("b"), model("c"), owner("Book 3")]

      assert_equal(
        [["You: c", "Owner: Book 3"], ["Owner: Book 2", "You: a"], ["Owner: Book 1"]],
        search("book", newer, [owner("Book 1")])
      )
    end

    it "stops reading when it has enough" do
      unread = Enumerator.new do |episodes|
        episodes << [owner("The book")]
        raise "read too far"
      end

      query = Lyre::Recall::Query.new(words: "book", first_day: nil, last_day: nil)

      assert_equal(1, Lyre::Recall.search(unread.lazy, query, max_results: 1).size)
    end

    it "shows the part of a long message that has the most words, never cutting one" do
      long = "#{"filler " * 80}the book of June #{"filler " * 80}"
      shown = search("book june", [owner(long)]).dig(0, 0)

      assert_match(/\AOwner: … (filler )+the book of June( filler)+ …\z/, shown)
    end

    it "shows the end of a long message when the words are there" do
      shown = search("book", [owner("#{"filler " * 100}the book")]).dig(0, 0)

      assert_match(/\AOwner: … (filler )+the book\z/, shown)
    end

    it "shows the start of a long message whose neighbour has the words" do
      long = "First #{"filler " * 100}"
      shown = search("book", [owner("The book"), model(long)]).dig(0, 1)

      assert_match(/\AYou: First( filler)+ …\z/, shown)
    end

    it "gives no more than 6,000 characters" do
      episodes = Array.new(20) { [owner("book #{"x" * 450}")] }

      assert_equal(12, search("book", *episodes, max_results: 20).size)
    end
  end
end
