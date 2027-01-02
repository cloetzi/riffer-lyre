# frozen_string_literal: true

require "test_helper"

describe Lyre::Extensions::Note do
  describe ".load" do
    def build(episode)
      loaded, = Lyre::Extensions::Note.load(nil, {})
      loaded.build(Lyre::Extensions::Mcp.call([], []), episode)
    end

    it "builds nothing without an episode" do
      assert_nil(build(nil))
    end

    it "builds the extension otherwise" do
      episode = Lyre::Extensions::Episode.new(
        id: "a",
        sessions: nil,
        learned: nil,
        forgetting: nil,
        note: nil,
        offers: nil,
        source: nil,
        clock: nil,
        tell: nil,
        ask: nil,
        approve: nil,
        show: nil
      )

      assert_equal("note", build(episode).name)
    end
  end
end
