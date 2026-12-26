# frozen_string_literal: true

module Lyre::Extensions::Mcp
  def self.call(servers, settings)
    settings_by_name = settings.to_h { |server_settings| [server_settings.name, server_settings] }
    tools = servers.flat_map { |server| offered_tools(server, settings_by_name.fetch(server.name)) }
    problems = clashes(tools)
    return problems.join("\n") if problems.any?

    tool_classes = tools.map(&:last)
    Riffer::Rig.extension("mcp") do |rig|
      tool_classes.each { |tool| rig.tool(tool) }
    end
  end

  def self.offered_tools(server, settings)
    server.tools.filter_map do |definition|
      caller = caller_for(server, definition.name, settings)
      next unless caller

      tool = Lyre::Mcp::Tool.build(
        server.name,
        caller,
        definition,
        timeout: settings.timeout,
        max_result: settings.max_result
      )
      ["\"#{Lyre::Mcp::Server.one_line(definition.name)}\" of server \"#{server.name}\"", tool]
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

  def self.clashes(tools)
    tools.group_by { |_origin, tool| tool.identifier }.filter_map do |identifier, same_name|
      next if same_name.one?

      "MCP tools #{same_name.map(&:first).join(" and ")} would have the same name, \"#{identifier}\""
    end
  end

  private_class_method :clashes
end
