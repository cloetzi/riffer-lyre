# frozen_string_literal: true

module Lyre::Mcp::ApprovalRequired
  def self.call_tool(name, _arguments)
    text = "The tool \"#{name}\" needs approval, and approvals do not exist yet. It was not called."
    {"content" => [{"type" => "text", "text" => text}], "isError" => true}
  end
end
