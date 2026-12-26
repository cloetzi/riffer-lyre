# frozen_string_literal: true

class Lyre::Mcp::Server
  CONNECT_SECONDS = 10
  MAX_PAUSE_SECONDS = 300
  MAX_REASON_LENGTH = 300

  def self.connect_all(connections, clock:, connect_seconds: CONNECT_SECONDS)
    results = connections
      .map { |name, connection| Thread.new { start(name, connection, clock:, connect_seconds:) } }
      .map(&:value)
    [results.filter_map { |server, _problem| server }, results.filter_map { |_server, problem| problem }]
  end

  def self.start(name, connection, clock:, connect_seconds:)
    tools = within(connect_seconds) do
      connection.connect
      connection.tools
    end

    [new(name:, connection:, tools:, clock:, connect_seconds:), nil]
  rescue MCP::Client::RequestHandlerError,
    MCP::Client::ValidationError,
    MCP::Client::ServerError,
    MCP::Client::PaginationLimitError,
    Timeout::Error => e
    [nil, "MCP server \"#{name}\" could not be connected, so its tools are missing: #{reason(e, connection.secrets)}"]
  end

  private_class_method :start

  def self.within(seconds, &)
    Timeout.timeout(seconds, nil, "no answer within #{seconds} seconds", &)
  end

  def self.reason(error, secrets)
    cause = error.original_error if error.is_a?(MCP::Client::RequestHandlerError)
    one_line(Lyre::Mcp::Redaction.call((cause || error).message, secrets))
  end

  def self.one_line(text)
    text.scrub.gsub(/[[:cntrl:][:space:]]+/, " ").slice(0, MAX_REASON_LENGTH).to_s
  end

  # @dynamic name, tools
  attr_reader :name, :tools

  def initialize(name:, connection:, tools:, clock:, connect_seconds: CONNECT_SECONDS)
    @name = name
    @connection = connection
    @tools = tools
    @clock = clock
    @connect_seconds = connect_seconds
    @connected = true
    @failures = 0
    @paused_until = 0.0
  end

  def call_tool(tool_name, arguments, &)
    return if yield

    wait = (@paused_until - @clock.call).ceil
    return error("MCP server \"#{@name}\" is down. The next try is possible in #{wait} seconds.") if wait.positive?

    result = call_connected(tool_name, arguments, &)
    resume if result
    result
  rescue MCP::Client::ServerError => e
    resume
    text = [e.message, e.data].grep(String).join(": ")
    error(Lyre::Mcp::Server.one_line(Lyre::Mcp::Redaction.call(text, @connection.secrets)))
  rescue MCP::Client::InputRequiredError
    resume
    error("The tool asks for user input, which is not supported.")
  rescue MCP::Client::RequestHandlerError, MCP::Client::ValidationError, Timeout::Error => e
    message = failure_message(Lyre::Mcp::Server.reason(e, @connection.secrets), sent: @connected)
    pause
    error(message)
  end

  def close
    Lyre::Mcp::Server.within(@connect_seconds) { end_session }
  rescue Timeout::Error
    nil
  end

  private

  def call_connected(tool_name, arguments, &)
    return unless @connected || reconnect(&)

    @connection.call_tool(tool_name, arguments, &)
  rescue MCP::Client::SessionExpiredError
    @connected = false
    return unless reconnect(&)

    @connection.call_tool(tool_name, arguments, &)
  end

  def reconnect
    attempt = Thread.new { open_session }
    begin
      until attempt.join(Lyre::Mcp::Connection::STOP_CHECK_SECONDS)
        return false if yield
      end

      @connected = true
    ensure
      attempt.kill
    end
  end

  def open_session
    Thread.current.report_on_exception = false
    Lyre::Mcp::Server.within(@connect_seconds) do
      end_session
      @connection.connect
    end
  end

  def end_session
    @connection.close
  rescue Faraday::Error, MCP::Client::RequestHandlerError
    nil
  end

  def resume
    @failures = 0
  end

  def pause
    @connected = false
    @paused_until = @clock.call + [2 ** @failures, MAX_PAUSE_SECONDS].min
    @failures += 1
  end

  def failure_message(reason, sent:)
    return "MCP server \"#{@name}\" could not be reached, so the call was not sent: #{reason}" unless sent

    "MCP server \"#{@name}\" failed during the call, which may still have taken effect: #{reason}"
  end

  def error(message)
    {"content" => [{"type" => "text", "text" => message}], "isError" => true}
  end
end
