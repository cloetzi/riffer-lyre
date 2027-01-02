# frozen_string_literal: true

require "test_helper"
require "support/attachments"

describe Lyre::Placeholder do
  describe ".add" do
    it "leaves a text without attachments as it is" do
      assert_equal(" Hi ", Lyre::Placeholder.add(" Hi ", []))
    end

    it "puts a word for each attachment behind the caption" do
      assert_equal(
        "Look [photo] [voice message] [from a voice message] [file]",
        Lyre::Placeholder.add("Look", %w[photo voice heard file].map { |kind| Attachments.photo(kind:) })
      )
    end

    it "names a file" do
      assert_equal("[file orders.csv]", Lyre::Placeholder.add("", [Attachments.file]))
    end

    it "is only that word when there is no caption" do
      assert_equal("[photo]", Lyre::Placeholder.add("", [Attachments.photo]))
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
