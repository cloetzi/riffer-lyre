# frozen_string_literal: true

require "test_helper"

describe Lyre::Placeholder do
  describe ".add" do
    it "leaves a text without attachments as it is" do
      assert_equal(" Hi ", Lyre::Placeholder.add(" Hi ", []))
    end

    it "puts a word for each attachment behind the caption" do
      assert_equal(
        "Look [photo] [voice message] [from a voice message] [file]",
        Lyre::Placeholder.add("Look", %w[photo voice heard file])
      )
    end

    it "is only that word when there is no caption" do
      assert_equal("[photo]", Lyre::Placeholder.add("", %w[photo]))
    end
  end

  describe ".add_saved" do
    it "takes the attachments of a saved message" do
      assert_equal(
        ["Hi", "Hi [photo]"],
        [{}, {attachments: [{kind: "photo"}]}].map { |message| Lyre::Placeholder.add_saved("Hi", message) }
      )
    end
  end
end
