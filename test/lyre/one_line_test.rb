# frozen_string_literal: true

require "test_helper"

describe Lyre::OneLine do
  describe ".of" do
    it "replaces bytes that are not valid text" do
      assert_equal("a\u{FFFD}b", Lyre::OneLine.of("a\xFFb"))
    end

    it "puts one space for each run of line breaks, spaces and control characters" do
      assert_equal("a b [2J c d", Lyre::OneLine.of("a\r\n \tb\e[2J\u{2028}c\u{9B}d"))
    end

    it "cuts the text to 300 characters" do
      assert_equal("x" * 300, Lyre::OneLine.of("x" * 301))
    end
  end
end
