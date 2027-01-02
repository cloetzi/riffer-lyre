# frozen_string_literal: true

module Lyre::Mcp::Tool
  CONTEXT_REFUSAL = "The argument \"context\" is not supported, so the tool was not called. Try without it."

  def self.identifier(server_name, tool_name)
    "#{clean(server_name)}__#{clean(tool_name)}"
  end

  def self.build(identifier, name, caller, definition, timeout:, max_result:, images: nil)
    description = definition.description.to_s
    input_schema = definition.input_schema
    tool = Class.new(Riffer::Tool)
    tool.identifier(identifier)
    tool.description(description.strip.empty? ? name : description)
    tool.timeout(timeout)
    tool.define_singleton_method(:parameters_schema) { |**| input_schema }
    tool.define_singleton_method(:strict_schema?) { false }
    tool.define_method(:call) do |context:, **arguments|
      # @type var context: Riffer::Agent::Context | Lyre::Mcp::Connection::json
      # @type var arguments: Hash[Symbol, Lyre::Mcp::Connection::json]
      # @type var cancel_flag: Riffer::Rig::Runtime::CancelFlag?
      # riffer lets a "context" argument from the model replace the agent's own context, and with it the
      # cancel flag: https://github.com/cloetzi/riffer-lyre/issues/28
      next Riffer::Tools::Response.error(CONTEXT_REFUSAL) unless context.is_a?(Riffer::Agent::Context)

      cancel_flag = context[:cancel_flag]
      result = caller.call_tool(name, arguments) { cancel_flag&.set? }
      next Riffer::Tools::Response.error("The call was cancelled.", type: :cancelled) unless result

      keep = -> (file) { images.add(identifier, file) } if images
      Lyre::Mcp::ToolResult.to_response(result, max_result:, keep:)
    end

    tool
  end

  def self.clean(name)
    name.gsub(/[^a-zA-Z0-9_-]/, "_")
  end

  private_class_method :clean
end
