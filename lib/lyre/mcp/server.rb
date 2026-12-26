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
    tools, reason = try(connect_seconds, connection.secrets) do
      connection.connect
      connection.tools
    end

    return [new(name:, connection:, tools:, clock:, connect_seconds:), nil] if tools

    [nil, "MCP server \"#{name}\" could not be connected, so its tools are missing: #{reason}"]
  end

  private_class_method :start

  def self.try(seconds, secrets, &)
    [Timeout.timeout(seconds, nil, "no answer within #{seconds} seconds", &), nil]
  rescue MCP::Client::RequestHandlerError,
    MCP::Client::ValidationError,
    MCP::Client::ServerError,
    MCP::Client::PaginationLimitError,
    Timeout::Error => e
    [nil, reason(e, secrets)]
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
    @tools = tools
    @clock = clock
    @connect_seconds = connect_seconds
    @secrets = connection.secrets
    @lock = Mutex.new
    @current = Lyre::Mcp::SharedConnection.new(connection, close_seconds: connect_seconds)
    @unclosed = [@current]
    @reconnecting = nil
    @failures = 0
    @paused_until = 0.0
  end

  def call_tool(tool_name, arguments, &)
    call_once(tool_name, arguments, repeat_expired: true, &)
  end

  def close
    reconnecting = @lock.synchronize { @reconnecting }
    reconnecting&.kill&.join
    @lock.synchronize { @unclosed }.map(&:close).each(&:join)
    nil
  end

  private

  def call_once(tool_name, arguments, repeat_expired:, &)
    return if yield

    connection, problem = acquire(&)
    return error(problem) if problem
    return unless connection

    begin
      result = connection.call_tool(tool_name, arguments, &)
      resume(connection) if result
      result
    rescue MCP::Client::ServerError => e
      resume(connection)
      text = [e.message, e.data].grep(String).join(": ")
      error(Lyre::Mcp::Server.one_line(Lyre::Mcp::Redaction.call(text, @secrets)))
    rescue MCP::Client::InputRequiredError
      resume(connection)
      error("The tool asks for user input, which is not supported.")
    rescue MCP::Client::RequestHandlerError, MCP::Client::ValidationError => e
      if repeat_expired && e.is_a?(MCP::Client::SessionExpiredError)
        connection.retire
        return call_once(tool_name, arguments, repeat_expired: false, &)
      end

      pause_after(connection)
      reason = Lyre::Mcp::Server.reason(e, @secrets)
      error("MCP server \"#{@name}\" failed during the call, which may still have taken effect: #{reason}")
    ensure
      connection.release
    end
  end

  def acquire
    loop do
      reconnecting = @lock.synchronize do
        wait = (@paused_until - @clock.call).ceil
        return [nil, "MCP server \"#{@name}\" is down. The next try is possible in #{wait} seconds."] if wait.positive?
        return [@current, nil] if @current.acquire

        @reconnecting ||= Thread.new { reconnect }
      end

      until reconnecting.join(Lyre::Mcp::Connection::STOP_CHECK_SECONDS)
        return [nil, nil] if yield
      end

      problem = reconnecting.value
      return [nil, problem] if problem
    end
  end

  def reconnect
    Thread.current.report_on_exception = false
    fresh, reason = Lyre::Mcp::Server.try(@connect_seconds, @secrets) { @current.reconnect }
    @lock.synchronize { fresh ? replace_current(fresh) : pause }
    "MCP server \"#{@name}\" could not be reached, so the call was not sent: #{reason}" if reason
  ensure
    @lock.synchronize { @reconnecting = nil }
  end

  def replace_current(connection)
    @current = Lyre::Mcp::SharedConnection.new(connection, close_seconds: @connect_seconds)
    @unclosed = [*@unclosed.reject(&:closed?), @current]
  end

  def resume(connection)
    @lock.synchronize { @failures = 0 unless connection.retired? }
  end

  def pause_after(connection)
    @lock.synchronize { pause if connection.retire }
  end

  def pause
    @paused_until = @clock.call + [2 ** @failures, MAX_PAUSE_SECONDS].min
    @failures += 1
  end

  def error(message)
    {"content" => [{"type" => "text", "text" => message}], "isError" => true}
  end
end
