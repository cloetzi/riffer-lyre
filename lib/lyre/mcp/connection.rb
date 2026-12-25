# frozen_string_literal: true

class Lyre::Mcp::Connection
  def initialize(url:, headers: {})
    transport = MCP::Client::HTTP.new(url:, headers:)
    @client = MCP::Client.new(transport:)
    @transport = transport
  end

  def connect
    @client.connect(client_info: {name: "lyre", version: Lyre::VERSION})
    nil
  end

  def tools
    @client.tools
  end

  def call_tool(name, arguments)
    response = @client.call_tool(name:, arguments:)
    result = response["result"] if response
    raise MCP::Client::ValidationError, "the answer to #{name} has no result" unless result.is_a?(Hash)

    result
  end

  def close
    @transport.close
    nil
  end
end
