# frozen_string_literal: true

require "test_helper"
require "sandbox"

describe Sandbox::CutText do
  describe ".of" do
    it "keeps a text that fits" do
      text = "é" * (Sandbox::CutText::LIMIT / 2)

      assert_equal(text, Sandbox::CutText.of(text))
    end
  end

  describe "#to_s" do
    it "replaces bytes that are no text" do
      assert_equal("a\u{FFFD}b", (Sandbox::CutText.new << "a\xFFb".b).to_s)
    end

    it "cuts what is too large, however it came, and says so" do
      cut = Sandbox::CutText.new
      3.times { cut << ("a" * 8_000) }

      assert_equal("#{"a" * 16_000}\n[Cut: these are the first 16000 of 24000 bytes.]", cut.to_s)
    end
  end
end
