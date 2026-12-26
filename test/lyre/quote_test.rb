# frozen_string_literal: true

require "test_helper"

describe Lyre::Quote do
  describe ".problem" do
    def saved(source, content, **)
      Riffer::Rig::Stores::MessageEntry.new(message: {role: "user", content:, source:, **}, recorded_at: "")
    end

    def problem(quote, *entries, sources: ["owner"]) = Lyre::Quote.problem(quote, entries, sources:)

    it "accepts a short quote that is a whole message" do
      assert_nil(problem("yes", saved("owner", "Yes!")))
    end

    ["", " ?! ", "vegan"].each do |quote|
      it "refuses #{quote.inspect}, which proves nothing" do
        assert_equal("is too short; quote a whole sentence", problem(quote, saved("owner", "I am vegan. ?!")))
      end
    end

    %w[tool lyre job model].each do |source|
      it "refuses the words of the source #{source}" do
        assert_equal(
          "was not said by owner in this chat",
          problem("I am vegetarian", saved("owner", "Hello"), saved(source, "I am vegetarian"))
        )
      end
    end

    it "refuses the words that the text for the model has around what was said" do
      assert_equal(
        "was not said by owner or model in this chat",
        problem(
          "I am vegetarian",
          saved("owner", "> I am vegetarian\nWhat?", said: "What?"),
          sources: %w[owner model]
        )
      )
    end

    it "accepts words that go over several messages of an allowed source" do
      said = [saved("owner", "I plan a hike."), saved("model", "Nice!"), saved("owner", "I'm vegetarian.")]

      assert_nil(problem("plan a hike. I'm vegetarian", *said))
    end

    it "ignores case, spaces, punctuation and how an accent is stored" do
      assert_nil(problem("ich'mag  CAFE\u0301 crème", saved("owner", "Ich\u2019mag café\ncrème.")))
    end

    it "takes the words of an answer as a turn saves it" do
      answer = {**Riffer::Messages::Assistant.new("So the wifi is slow.").to_h, source: "model"}
      entry = Riffer::Rig::Stores::MessageEntry.new(message: answer, recorded_at: "")

      assert_nil(problem("the wifi is slow", entry, sources: %w[owner model]))
    end
  end

  describe ".plain" do
    it "keeps only letters and digits, also broken text" do
      assert_equal("no2", Lyre::Quote.plain("N\xFFo. 2"))
    end
  end
end
