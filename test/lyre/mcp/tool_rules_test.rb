# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::ToolRules do
  describe ".decide" do
    it "asks for a tool on the ask list" do
      assert_equal(:ask, Lyre::Mcp::ToolRules.decide("create_event", allow: ["get_*"], ask: ["create_event"]))
    end

    it "asks for a tool on both lists" do
      assert_equal(:ask, Lyre::Mcp::ToolRules.decide("create_event", allow: ["create_event"], ask: ["create_*"]))
    end

    it "allows a tool on the allow list" do
      assert_equal(:allow, Lyre::Mcp::ToolRules.decide("get_event", allow: %w[list_* get_*], ask: ["create_event"]))
    end

    [
      ["get_*", "get_"],
      ["*_event", "get_event"],
      ["get_*_by_*", "get_event_by_id"],
      ["*", "anything"],
      ["get_*", "get_a\nb"],
      ["get[1]", "get[1]"],
      ["get?", "get?"],
      ["get\\d", "get\\d"]
    ].each do |pattern, tool_name|
      it "matches #{tool_name.inspect} with #{pattern.inspect}" do
        assert_equal(:allow, Lyre::Mcp::ToolRules.decide(tool_name, allow: [pattern]))
      end
    end

    it "hides a tool on neither list" do
      assert_equal(:hide, Lyre::Mcp::ToolRules.decide("delete_event", allow: ["get_*"], ask: ["create_event"]))
    end

    it "hides every tool without lists" do
      assert_equal(:hide, Lyre::Mcp::ToolRules.decide("get_event"))
    end

    [
      ["get_event", "get_events"],
      ["get_event", "forget_event"],
      ["get_event", "get_event\n"],
      ["get_event", "delete_all\nget_event"],
      ["*_event", "get_events"],
      ["get_*", "forget_event"],
      ["get_*", "GET_EVENT"],
      ["", "get_event"],
      ["get[12]", "get1"],
      ["get?", "gets"],
      ["get?", "ge"],
      ["get.event", "get_event"],
      ["{get,list}", "get"],
      ["get\\*", "get*"]
    ].each do |pattern, tool_name|
      it "does not match #{tool_name.inspect} with #{pattern.inspect}" do
        assert_equal(:hide, Lyre::Mcp::ToolRules.decide(tool_name, allow: [pattern]))
      end
    end
  end
end
