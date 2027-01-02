# frozen_string_literal: true

require "test_helper"
require "support/offered_episode"

describe Lyre::Extensions::Note do
  describe ".load" do
    def build(episode)
      loaded, = Lyre::Extensions::Note.load(nil, {})
      loaded.build(Lyre::Extensions::Mcp.call([], []), episode)
    end

    def episode(chat)
      Lyre::Extensions::Episode.new(id: "a", sessions: nil, learned: nil, source: nil, clock: nil, run_ruby: nil, chat:)
    end

    it "builds nothing without an episode" do
      assert_nil(build(nil))
    end

    it "builds nothing for an episode outside a chat" do
      assert_nil(build(episode(nil)))
    end

    it "builds the extension otherwise" do
      assert_equal("note", build(episode(OfferedEpisode.chat)).name)
    end
  end
end
