# frozen_string_literal: true

class Lyre::Mcp::SharedConnection
  def initialize(connection, close_seconds:)
    @connection = connection
    @close_seconds = close_seconds
    @lock = Mutex.new
    @users = 0
    @retired = false
    @closing = nil
  end

  def acquire
    @lock.synchronize do
      next false if @retired

      @users += 1
      true
    end
  end

  def release
    @lock.synchronize do
      @users -= 1
      close_when_unused
    end

    nil
  end

  def retire
    @lock.synchronize do
      next false if @retired

      @retired = true
      close_when_unused
      true
    end
  end

  def retired?
    @lock.synchronize { @retired }
  end

  def closed?
    closing = @lock.synchronize { @closing }
    !closing.nil? && !closing.alive?
  end

  def tools = @connection.tools

  def call_tool(name, arguments, &)
    @connection.call_tool(name, arguments, &)
  end

  def reconnect
    @connection.reconnect
  end

  def close
    @lock.synchronize do
      @retired = true
      closing
    end
  end

  private

  def close_when_unused
    closing if @retired && @users.zero?
  end

  def closing
    @closing ||= Thread.new { end_session }
  end

  def end_session
    Thread.current.report_on_exception = false
    Timeout.timeout(@close_seconds) { @connection.close }
  rescue Timeout::Error, Faraday::Error, MCP::Client::RequestHandlerError
    nil
  end
end
