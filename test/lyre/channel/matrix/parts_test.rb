# frozen_string_literal: true

require "test_helper"

describe Lyre::Channel::Matrix::Parts do
  def split(text) = Lyre::Channel::Matrix::Parts.split(text)

  describe ".split" do
    it "keeps a short text whole" do
      assert_equal(["Hello.\n\nBye."], split("Hello.\n\nBye."))
    end

    it "splits between lines" do
      lines = Array.new(3) { |number| "#{number}#{"x" * 2900}\n" }

      assert_equal([lines.take(2).join, lines.fetch(2)], split(lines.join))
    end

    it "splits a long line between words" do
      words = "word " * 2000
      parts = split(words)

      assert_equal([words, true], [parts.join, parts.all? { |part| part.end_with?(" ") }])
    end

    it "splits a long word by characters, none cut in half" do
      word = "🦊" * 4000
      parts = split(word)

      assert_equal([word, true], [parts.join, parts.all? { |part| part.valid_encoding? && part.bytesize <= 6000 }])
    end

    it "closes a code block at the end of a part and opens it again in the next" do
      code = Array.new(2) { |number| "#{number}#{"x" * 3500}\n" }

      assert_equal(
        ["```ruby\n#{code.fetch(0)}```\n", "```ruby\n#{code.fetch(1)}```\nDone."],
        split("```ruby\n#{code.join}```\nDone.")
      )
    end

    it "opens no code block again that has ended" do
      long = "#{"x" * 5990}\n"

      assert_equal(["```\na\n```\n", long], split("```\na\n```\n#{long}"))
    end

    it "takes another fence inside a code block as code" do
      long = "#{"x" * 5990}\n"

      assert_equal(["~~~~\n```\n~~~\n~~~~\n", "~~~~\n#{long}"], split("~~~~\n```\n~~~\n#{long}"))
    end
  end
end
