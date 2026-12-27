# frozen_string_literal: true

require "psych"
require "support/mcp_test_server"

module Learning::Tools
  WRITTEN = Psych.load_file(File.join(__dir__, "tools.yml")).freeze

  def self.start(answers)
    McpTestServer.modern do |mcp|
      WRITTEN.each do |name, tool|
        answer = answers.fetch(name, tool.fetch("answer"))
        needs = tool.fetch("needs", {})
        mcp.define_tool(name:, description: tool.fetch("description"), input_schema: schema(tool)) do |**given|
          missing = needs.find { |argument, _refusal| given[argument.to_sym].to_s.empty? }&.last
          MCP::Tool::Response.new([{type: "text", text: missing || answer}], error: !missing.nil?)
        end
      end
    end
  end

  def self.schema(tool)
    required = tool.fetch("arguments")
    properties = (required + tool.fetch("optional", [])).to_h { |argument| [argument, {type: "string"}] }
    {type: "object", properties:, required:}
  end

  private_class_method :schema
end
