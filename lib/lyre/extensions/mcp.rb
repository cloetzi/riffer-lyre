# frozen_string_literal: true

module Lyre::Extensions::Mcp
  MAX_IDENTIFIER_LENGTH = 64
  MAX_DEFINITION_LENGTH = 20_000
  MAX_PRINTED_NAME_LENGTH = 64

  def self.call(servers, settings)
    settings_by_name = settings.to_h { |server_settings| [server_settings.name, server_settings] }
    offered = servers.flat_map { |server| offered_tools(server, settings_by_name.fetch(server.name)) }
    uses = offered.map { |_origin, identifier| identifier }.tally
    usable, left_out = offered.partition { |_origin, identifier, tool| tool && uses.fetch(identifier) == 1 }
    tool_classes = usable.filter_map { |_origin, _identifier, tool| tool }
    notices = left_out.map do |origin, identifier, _tool, fault|
      "MCP tool #{origin} was left out: #{fault || "another tool has the same name, \"#{identifier}\""}"
    end

    [Riffer::Rig.extension("mcp") { |rig| tool_classes.each { |tool| rig.tool(tool) } }, notices]
  end

  def self.offered_tools(server, settings)
    server.tools.filter_map do |definition|
      name = definition.name
      printed_name = Lyre::Mcp::Server.one_line(name.to_s)[0, MAX_PRINTED_NAME_LENGTH].inspect
      origin = "#{printed_name} of server \"#{server.name}\""
      unless name.is_a?(String) && name.valid_encoding? && !name.strip.empty?
        next [origin, nil, nil, "its name is not a non-empty string"]
      end

      caller = caller_for(server, name, settings)
      next unless caller

      identifier = Lyre::Mcp::Tool.identifier(server.name, name)
      fault = definition_fault(identifier, definition)
      next [origin, identifier, nil, fault] if fault

      tool = Lyre::Mcp::Tool.build(
        identifier,
        name,
        caller,
        definition,
        timeout: settings.timeout,
        max_result: settings.max_result
      )
      [origin, identifier, tool, nil]
    end
  end

  private_class_method :offered_tools

  def self.caller_for(server, tool_name, settings)
    case Lyre::Mcp::ToolRules.decide(tool_name, allow: settings.allow, ask: settings.ask)
    when :allow
      server
    when :ask
      Lyre::Mcp::ApprovalRequired
    end
  end

  private_class_method :caller_for

  def self.definition_fault(identifier, definition)
    if identifier.length > MAX_IDENTIFIER_LENGTH
      return "its name with the server's is longer than #{MAX_IDENTIFIER_LENGTH} characters"
    end

    schema = definition.input_schema
    unless schema.is_a?(Hash) && schema["type"] == "object"
      return "its input schema is not an object with \"type\": \"object\""
    end

    length = JSON.generate([definition.name, definition.description, schema]).length
    "its definition is longer than #{MAX_DEFINITION_LENGTH} characters" if length > MAX_DEFINITION_LENGTH
  rescue JSON::GeneratorError
    "its definition is not valid UTF-8"
  end

  private_class_method :definition_fault
end
