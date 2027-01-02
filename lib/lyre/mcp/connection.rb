# frozen_string_literal: true

class Lyre::Mcp::Connection
  STOP_CHECK_SECONDS = 0.05
  HTTP_TIMEOUT_MARGIN = 1.1
  REFUSED = %i[bad_request not_found].freeze

  # @dynamic timeout, sign_in
  attr_reader :timeout, :sign_in

  def initialize(url:, timeout:, headers: {}, secrets: [], sign_in: nil)
    @url = url
    @timeout = timeout
    @headers = headers
    @secrets = secrets
    @sign_in = sign_in
    http_timeout = timeout * HTTP_TIMEOUT_MARGIN
    transport = MCP::Client::HTTP.new(url:, headers:, max_reconnection_wait: http_timeout) do |http|
      http.options.timeout = http_timeout
      http.proxy = nil if http.scheme == "http"
      http.request(:authorization, "Bearer", -> { sign_in.access_token }) if sign_in
    end

    @client = MCP::Client.new(transport:)
    @transport = transport
  end

  def secrets = @secrets + (@sign_in&.secrets || [])

  def connect
    signed_in { @client.connect(client_info: {name: "lyre", version: Lyre::VERSION}) }
    nil
  end

  def sign_in_challenge
    connect
    {}
  rescue MCP::Client::RequestHandlerError => e
    raise unless e.error_type == :unauthorized

    challenge(e)
  end

  def reconnect
    fresh = Lyre::Mcp::Connection.new(
      url: @url,
      timeout: @timeout,
      headers: @headers,
      secrets: @secrets,
      sign_in: @sign_in
    )
    fresh.connect
    fresh
  end

  def modern?
    @transport.modern?
  end

  def tools = naming_expired_session { signed_in { @client.tools } }

  def call_tool(name, arguments)
    return if yield

    cancellation = MCP::Cancellation.new unless modern?
    request = Thread.new { request_tool(name, arguments, cancellation) }
    begin
      naming_expired_session do
        until request.join(STOP_CHECK_SECONDS)
          return if yield
        end
      end

      result_of(name, request.value)
    ensure
      cancellation ? cancellation.cancel(reason: "stopped by the client") : request.kill
    end
  end

  def close
    @transport.close
    nil
  end

  private

  def naming_expired_session
    yield
  rescue MCP::Client::RequestHandlerError => e
    raise if @transport.connected? || !REFUSED.include?(e.error_type)

    raise MCP::Client::SessionExpiredError.new(e.message, e.request, original_error: e.original_error)
  end

  def request_tool(name, arguments, cancellation)
    Thread.current.report_on_exception = false
    signed_in do
      next @client.call_tool(name:, arguments:, cancellation:) if cancellation

      @client.call_tool(name:, arguments:, progress_token: SecureRandom.uuid)
    end
  end

  def signed_in(&)
    sign_in = @sign_in
    return yield unless sign_in

    begin
      renewing(sign_in, &)
    rescue MCP::Client::RequestHandlerError => e
      raise unless e.error_type == :forbidden && challenge(e)["error"] == "insufficient_scope"

      raise sign_in.needed
    end
  end

  def renewing(sign_in)
    token = sign_in.access_token
    raise sign_in.needed unless token

    begin
      yield
    rescue MCP::Client::RequestHandlerError => e
      raise unless e.error_type == :unauthorized

      sign_in.renew(token, challenge(e)["resource_metadata"])
      yield
    end
  end

  def challenge(error)
    refusal = error.original_error
    headers = (refusal.is_a?(Faraday::Error) && refusal.response_headers) || {}
    MCP::Client::OAuth::Discovery.parse_www_authenticate(headers["WWW-Authenticate"])
  end

  def result_of(name, response)
    result = response["result"] if response
    raise MCP::Client::ValidationError, "the answer to #{name} has no result" unless result.is_a?(Hash)

    result
  end
end
