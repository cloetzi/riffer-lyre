# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::ApprovalRequired do
  describe ".call_tool" do
    it "answers with an error that names the tool and the missing approval" do
      text = "The tool \"delete\" needs approval, and approvals do not exist yet. It was not called."

      assert_equal(
        {"content" => [{"type" => "text", "text" => text}], "isError" => true},
        Lyre::Mcp::ApprovalRequired.call_tool("delete", {})
      )
    end
  end
end
