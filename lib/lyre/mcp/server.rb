# frozen_string_literal: true

class Lyre::Mcp::Server
  CONNECT_SECONDS = 10
  MAX_PAUSE_SECONDS = 300
  SIGN_IN_CHECK_SECONDS = 2
  WAIT = -> (seconds) { sleep(seconds) }
  NOT_CONNECTED = "could not be connected, so its tools are missing"
  NOT_SENT = "could not be reached, so the call was not sent"
  NOT_FINISHED = "failed during the call, which may still have taken effect"

  Listing = Data.define(:tools, :problem)

  def self.connect_all(connections, clock:, connect_seconds: CONNECT_SECONDS, wait: WAIT)
    connections
      .map { |name, connection| Thread.new { start(name, connection, clock:, connect_seconds:, wait:) } }
      .map(&:value)
  end

  def self.start(name, connection, clock:, connect_seconds:, wait:)
    tools, failure = try(connect_seconds) do
      connection.connect
      connection.tools
    end

    problem = problem_of(name, NOT_CONNECTED, failure, connection.secrets) if failure
    listing = Listing.new(tools: tools || [], problem:)
    server = new(name:, connection:, listing:, clock:, connect_seconds:, wait:)
    server.keep_trying if problem
    server
  end

  private_class_method :start

  def self.try(seconds, &)
    [Timeout.timeout(seconds, nil, "no answer within #{seconds} seconds", &), nil]
  rescue MCP::Client::RequestHandlerError,
    MCP::Client::ValidationError,
    MCP::Client::ServerError,
    MCP::Client::PaginationLimitError,
    Lyre::Mcp::SignIn::Needed,
    Lyre::Mcp::SignIn::NotRenewed,
    Timeout::Error => e
    [nil, e]
  end

  def self.problem_of(name, outcome, error, secrets)
    return error.message if error.is_a?(Lyre::Mcp::SignIn::Needed)

    "MCP server \"#{name}\" #{outcome}: #{reason(error, secrets)}"
  end

  def self.reason(error, secrets)
    cause = error.original_error if error.is_a?(MCP::Client::RequestHandlerError)
    Lyre::OneLine.of(Lyre::Mcp::Redaction.call((cause || error).message, secrets))
  end

  # @dynamic name, listing
  attr_reader :name, :listing

  def initialize(name:, connection:, listing:, clock:, connect_seconds: CONNECT_SECONDS, wait: WAIT)
    @name = name
    @listing = listing
    @clock = clock
    @connect_seconds = connect_seconds
    @call_seconds = connection.timeout
    @wait = wait
    @first = connection
    @sign_in = connection.sign_in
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

  def keep_trying
    pause_after(@current) unless await_sign_in
    @lock.synchronize { retry_in_background }
    nil
  end

  def close
    @lock.synchronize { @retrying }&.kill&.join
    @lock.synchronize { @reconnecting }&.kill&.join
    @sign_in&.close(@connect_seconds)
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
      error(Lyre::OneLine.of(Lyre::Mcp::Redaction.call(text, @first.secrets)))
    rescue MCP::Client::InputRequiredError
      resume(connection)
      error("The tool asks for user input, which is not supported.")
    rescue Lyre::Mcp::SignIn::Needed => e
      resume(connection) unless await_sign_in
      error(e.message)
    rescue Lyre::Mcp::SignIn::NotRenewed => e
      pause_after(connection)
      error(problem(NOT_SENT, e))
    rescue MCP::Client::RequestHandlerError, MCP::Client::ValidationError => e
      if repeat_expired && e.is_a?(MCP::Client::SessionExpiredError)
        connection.retire
        return call_once(tool_name, arguments, repeat_expired: false, &)
      end

      pause_after(connection)
      error(problem(NOT_FINISHED, e))
    ensure
      connection.release
    end
  end

  def list_tools(connection)
    tools, failure = Lyre::Mcp::Server.try(@call_seconds) { tools_in_session(connection) }
    if tools
      resume(connection)
      @lock.synchronize { @listing = Listing.new(tools:, problem: nil) }
    elsif failure
      pause_after(connection) unless await_sign_in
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
      needed = await_sign_in
      return [nil, needed] if needed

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
    failure = reconnect
    problem(NOT_SENT, failure) if failure
  ensure
    @lock.synchronize { @reconnecting = nil }
  end

  def sign_in_problem
    sign_in = @sign_in
    sign_in.problem if sign_in&.signed_out?
  end

  def await_sign_in
    problem = sign_in_problem
    return unless problem

    @lock.synchronize do
      @current.retire
      @listing = Listing.new(tools: [], problem:)
      @paused_until = 0.0
      retry_in_background
    end

    problem
  end

  def retry_in_background
    return if @retrying

    @retrying = Thread.new { retry_until_connected }
  end

  def retry_until_connected
    loop do
      @wait.call(sign_in_problem ? SIGN_IN_CHECK_SECONDS : [@paused_until - @clock.call, 0.0].max)
      next if sign_in_problem

      reconnect_once&.join
      break if @lock.synchronize { stop_retrying unless @listing.problem }
    end
  end

  def reconnect_once
    @lock.synchronize { @reconnecting ||= Thread.new { reconnect_for_calls } if @current.retired? }
  end

  def stop_retrying
    @retrying = nil
    @failures = 0
  end

  def reconnect
    # @type var fresh: Lyre::Mcp::Connection?
    fresh = nil
    tools, failure = Lyre::Mcp::Server.try(@connect_seconds) do
      fresh = connection = @current.reconnect
      connection.tools
    end

    @lock.synchronize do
      replace_current(fresh) if fresh
      if tools
        @listing = Listing.new(tools:, problem: nil)
        @paused_until = 0.0
      else
        @current.retire
        pause
      end
    end

    await_sign_in
    failure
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

  def problem(outcome, error) = Lyre::Mcp::Server.problem_of(@name, outcome, error, @first.secrets)

  def error(message)
    {"content" => [{"type" => "text", "text" => message}], "isError" => true}
  end
end
