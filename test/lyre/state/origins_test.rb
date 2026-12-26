# frozen_string_literal: true

require "test_helper"

describe Lyre::State::Origins do
  describe ".add_to_session" do
    def sources(*messages)
      lines = messages.map { |message| {type: "message", message:} }
      Lyre::State::Origins.add_to_session(lines).map { |line| line.fetch(:message).fetch(:source) }
    end

    it "leaves everything alone that is not a message" do
      lines = [{type: "header", id: "a"}, {type: "episode", id: "a"}]

      assert_equal(lines, Lyre::State::Origins.add_to_session(lines))
    end

    it "keeps the source that a message has" do
      assert_equal(%w[owner lyre], sources({role: "user", source: "owner"}, {role: "user", source: "lyre"}))
    end

    it "gives a message without a source the one of its role" do
      roles = %w[system user assistant tool]

      assert_equal(%w[lyre owner model tool], sources(*roles.map { |role| {role:} }))
    end

    it "does not take a changed context for the owner's words" do
      assert_equal(["lyre"], sources({role: "user", context_update: {}}))
    end
  end

  describe ".add_to_journal" do
    def prompts(started)
      received = {type: "received", id: "$1", text: "Hello?"}
      lines = Lyre::State::Origins.add_to_journal([received, {type: "started", id: "$1", prompt: started}])
      [lines.first == received, lines.last.fetch(:prompt)]
    end

    it "takes the prompt of a turn for the owner's message" do
      assert_equal([true, {text: "Hello?", source: "owner", ref: "$1", said: nil}], prompts("Hello?"))
    end

    it "does not know the id of a message that was sent again" do
      assert_equal([true, {text: "First", source: "owner", ref: nil, said: nil}], prompts("First"))
    end
  end
end
