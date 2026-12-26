# frozen_string_literal: true

require "test_helper"

describe Lyre::Extensions::Loaded do
  describe "#build" do
    it "builds the extension with the tools of the MCP servers that are offered now" do
      offer = Lyre::Extensions::Mcp.call([], [])

      assert_same(
        offer.extension,
        Lyre::Extensions::Loaded.new({}) { |mcp, _episode| mcp.extension }.build(offer, nil)
      )
    end
  end
end
