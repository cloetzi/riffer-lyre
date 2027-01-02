# frozen_string_literal: true

require "test_helper"

describe Lyre::State::Redaction do
  let(:redaction) { Lyre::State::Redaction.new(["my sister Ann"]) }

  describe "#match?" do
    it "finds words after a line break that YAML or JSON wrote as an escape" do
      short = Lyre::State::Redaction.new(["Ann"])

      assert_equal([true, true], [redaction.match?("my\\nsister\\nAnn"), short.match?("Call\\nAnn")])
    end

    it "looks for the words, whatever the case, the spaces and the signs" do
      texts = ["My brother Ann", "It's MY  sister, *Ann*!"]

      assert_equal([false, true], texts.map { |text| redaction.match?(text) })
    end
  end

  describe "#match? with a few letters" do
    def matches(*texts, quote: "Ann")
      short = Lyre::State::Redaction.new([quote])
      texts.map { |text| short.match?(text) }
    end

    it "looks for whole words, because other words can have the same letters" do
      assert_equal([true, true, false, false, false], matches("ANN!", "It's Ann's dog", "Planning", "An n", "Annual"))
    end

    it "takes any signs between the words" do
      assert_equal([true, true, false], matches("47-11", "47 11", "147 11", quote: "47 11"))
    end

    it "takes letters with accents as part of a word" do
      assert_equal([true, false, false], matches("Zoé", "Zoéline", "Zoe", quote: "Zoé"))
    end
  end

  describe "#line" do
    it "keeps what names a thing rather than says something" do
      line = {type: "message", id: "my sister Ann", at: 1, message: {source: "owner", ref: "my sister Ann"}}

      assert_equal(line, redaction.line(line))
    end

    it "keeps where an attachment is, but not its caption" do
      attachments = [{kind: "photo", media_type: "image/jpeg", size: 1, reference: "my sister Ann", sha256: "abc"}]

      assert_equal({text: "[deleted]", attachments:}, redaction.line({text: "My sister Ann", attachments:}))
    end

    it "replaces the name of an offer, which can be a whole reminder" do
      offer = {type: "offer", kind: "reminder", status: "waiting", name: "text: my sister Ann"}

      assert_equal({**offer, name: "[deleted]"}, redaction.line(offer))
    end

    it "replaces the name of a learned skill in the name of its file" do
      paths = %w[skills/my-sister-ann/SKILL.md offers/my-sister-ann/SKILL.md skills/plan/SKILL.md]
      cleaned = paths.map { |file| redaction.line({file:}).fetch(:file) }

      assert_equal(%w[skills/deleted/SKILL.md offers/deleted/SKILL.md skills/plan/SKILL.md], cleaned)
    end

    it "replaces every text that has the words, however deep" do
      line = {
        type: "message",
        message: {source: "owner", said: "My sister Ann", parts: [{text: "Ann?"}, "my sister Ann"]}
      }
      cleaned = {type: "message", message: {source: "owner", said: "[deleted]", parts: [{text: "Ann?"}, "[deleted]"]}}

      assert_equal(cleaned, redaction.line(line))
    end

    it "replaces the words inside the arguments of a tool call, which stay JSON" do
      arguments = JSON.generate({name: "My sister Ann", file: "USER.md"})

      assert_equal({arguments: "{\"name\":\"[deleted]\",\"file\":\"USER.md\"}"}, redaction.line({arguments:}))
    end

    it "replaces a text that only looks like JSON" do
      assert_equal({text: "[deleted]"}, redaction.line({text: "[1] my sister Ann"}))
    end

    it "keeps JSON without the words as it was written" do
      line = {arguments: "{ \"a\": 1 }"}

      assert_equal(line, redaction.line(line))
    end
  end
end
