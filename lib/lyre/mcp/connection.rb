# frozen_string_literal: true

class Lyre::Mcp::Connection
  STOP_CHECK_SECONDS = 0.05
  HTTP_TIMEOUT_MARGIN = 1.1
  REFUSED = %i[bad_request not_found].freeze

  # @dynamic secrets
  attr_reader :secrets

  def initialize(url:, timeout:, headers: {}, secrets: [])
    @url = url
    @timeout = timeout
    @headers = headers
    @secrets = secrets
    http_timeout = timeout * HTTP_TIMEOUT_MARGIN
    transport = MCP::Client::HTTP.new(url:, headers:, max_reconnection_wait: http_timeout) do |http|
      http.options.timeout = http_timeout
      http.proxy = nil if http.scheme == "http"
    end

    @client = MCP::Client.new(transport:)
    @transport = transport
  end

  def connect
    @client.connect(client_info: {name: "lyre", version: Lyre::VERSION})
    nil
  end

  def reconnect
    fresh = Lyre::Mcp::Connection.new(url: @url, timeout: @timeout, headers: @headers, secrets: @secrets)
    fresh.connect
    # The mcp gem sends the Mcp-Param headers that a tool asks for only on a connection that has listed the tools:
    # https://github.com/modelcontextprotocol/ruby-sdk/blob/v1.15.0/lib/mcp/client/http.rb#L950
    fresh.tools if fresh.modern?
    fresh
  end

  def modern?
    @transport.modern?
  end

  def tools
    @client.tools
  end

  def call_tool(name, arguments)
    return if yield

    cancellation = MCP::Cancellation.new unless modern?
    request = Thread.new { request_tool(name, arguments, cancellation) }
    begin
      until request.join(STOP_CHECK_SECONDS)
        return if yield
      end

      result_of(name, request.value)
    rescue MCP::Client::RequestHandlerError => e
      raise if @transport.connected? || !REFUSED.include?(e.error_type)

      raise MCP::Client::SessionExpiredError.new(e.message, e.request, original_error: e.original_error)
    ensure
      cancellation ? cancellation.cancel(reason: "stopped by the client") : request.kill
    end
  end

  def close
    @transport.close
    nil
  end

  private

  def request_tool(name, arguments, cancellation)
    Thread.current.report_on_exception = false
    return @client.call_tool(name:, arguments:, cancellation:) if cancellation

    @client.call_tool(name:, arguments:, progress_token: SecureRandom.uuid)
  end

  def result_of(name, response)
    result = response["result"] if response
    raise MCP::Client::ValidationError, "the answer to #{name} has no result" unless result.is_a?(Hash)

    result
  end
end
