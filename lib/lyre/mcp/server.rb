# frozen_string_literal: true

class Lyre::Mcp::Server
  CONNECT_SECONDS = 10
  MAX_PAUSE_SECONDS = 300
  WAIT = -> (seconds) { sleep(seconds) }

  Listing = Data.define(:tools, :problem)

  def self.connect_all(connections, clock:, connect_seconds: CONNECT_SECONDS, wait: WAIT)
    connections
      .map { |name, connection| Thread.new { start(name, connection, clock:, connect_seconds:, wait:) } }
      .map(&:value)
  end

  def self.start(name, connection, clock:, connect_seconds:, wait:)
    tools, reason = try(connect_seconds, connection.secrets) do
      connection.connect
      connection.tools
    end

    problem = "MCP server \"#{name}\" could not be connected, so its tools are missing: #{reason}" if reason
    server = new(name:, connection:, listing: Listing.new(tools: tools || [], problem:), clock:, connect_seconds:)
    server.keep_trying(wait) if problem
    server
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
    Lyre::OneLine.of(Lyre::Mcp::Redaction.call((cause || error).message, secrets))
  end

  # @dynamic name, listing
  attr_reader :name, :listing

  def initialize(name:, connection:, listing:, clock:, connect_seconds: CONNECT_SECONDS)
    @name = name
    @listing = listing
    @clock = clock
    @connect_seconds = connect_seconds
    @call_seconds = connection.timeout
    @secrets = connection.secrets
    @lock = Mutex.new
    @current = Lyre::Mcp::SharedConnection.new(connection, close_seconds: connect_seconds)
    @unclosed = [@current]
    @reconnecting = nil
    @retrying = nil
    @failures = 0
    @paused_until = 0.0
  end

  def call_tool(tool_name, arguments, &)
    call_once(tool_name, arguments, repeat_expired: true, &)
  end

  def read_tools_again
    return if @listing.problem

    connection, = acquire { false }
    return unless connection

    begin
      list_tools(connection)
    ensure
      connection.release
    end
  end

  def keep_trying(wait)
    pause_after(@current)
    @retrying = Thread.new { retry_until_connected(wait) }
    nil
  end

  def close
    attempts = @lock.synchronize { [@retrying, @reconnecting] }
    attempts.compact.each { |attempt| attempt.kill.join }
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
      error(Lyre::OneLine.of(Lyre::Mcp::Redaction.call(text, @secrets)))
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

  def list_tools(connection)
    tools, reason = Lyre::Mcp::Server.try(@call_seconds, @secrets) { tools_in_session(connection) }
    if tools
      resume(connection)
      @lock.synchronize { @listing = Listing.new(tools:, problem: nil) }
    elsif reason
      pause_after(connection)
    else
      connection.retire
      fresh, = acquire { false }
      fresh&.release
    end
  end

  def tools_in_session(connection)
    connection.tools
  rescue MCP::Client::SessionExpiredError
    nil
  end

  def acquire
    loop do
      reconnecting = @lock.synchronize do
        wait = (@paused_until - @clock.call).ceil
        return [nil, "MCP server \"#{@name}\" is down. The next try is possible in #{wait} seconds."] if wait.positive?
        return [@current, nil] if @current.acquire

        @reconnecting ||= Thread.new { reconnect_for_calls }
      end

      until reconnecting.join(Lyre::Mcp::Connection::STOP_CHECK_SECONDS)
        return [nil, nil] if yield
      end

      problem = reconnecting.value
      return [nil, problem] if problem
    end
  end

  def reconnect_for_calls
    Thread.current.report_on_exception = false
    reason = reconnect
    "MCP server \"#{@name}\" could not be reached, so the call was not sent: #{reason}" if reason
  ensure
    @lock.synchronize { @reconnecting = nil }
  end

  def retry_until_connected(wait)
    loop do
      wait.call([@paused_until - @clock.call, 0.0].max)
      break unless reconnect
    end

    @lock.synchronize { @failures = 0 }
  end

  def reconnect
    # @type var fresh: Lyre::Mcp::Connection?
    fresh = nil
    tools, reason = Lyre::Mcp::Server.try(@connect_seconds, @secrets) do
      fresh = connection = @current.reconnect
      connection.tools
    end

    @lock.synchronize do
      replace_current(fresh) if fresh
      if tools
        @listing = Listing.new(tools:, problem: nil)
      else
        @current.retire
        pause
      end
    end

    reason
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
