# frozen_string_literal: true

class Lyre::Conversation
  # @dynamic id
  attr_reader :id

  def initialize(id:, agent:, sessions:, clock:)
    @id = id
    @agent = agent
    @sessions = sessions
    @clock = clock
    @definitions = {}
    @told = []
    @down = []
  end

  def turn(text, output, stopped:)
    @stopped = stopped
    mcp = @agent.mcp
    runtime = runtime_with(mcp)
    tell_missing(mcp, output)
    Lyre::Turn.call(runtime, text, output)
  end

  def cancel
    @runtime&.cancel
  end

  def open? = !@runtime.nil?

  def close
    @runtime&.close
    @runtime = nil
  end

  private

  def runtime_with(mcp)
    runtime = @runtime
    if runtime.nil?
      runtime = build_runtime(mcp)
    elsif mcp.definitions != @definitions
      @agent.rebuild_runtime(runtime, mcp:)
    end

    @definitions = mcp.definitions
    @runtime = runtime
  end

  def tell_missing(mcp, output)
    down = mcp.down.keys
    problems = mcp.down.values + mcp.left_out
    back = (@down - down).map { |name| "MCP server \"#{name}\" is connected now, so its tools are back." }
    (back + (problems - @told)).each { |line| output.notice(line) }
    @told |= problems
    @down = down
  end

  def build_runtime(mcp)
    snapshot = Lyre::State::Transcript.snapshot(@sessions, @id)
    runtime = @agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, mcp:, snapshot:)
    Lyre::State::Transcript.record(runtime, @sessions, clock: @clock)
    runtime.on_message { runtime.cancel if @stopped.call }
    runtime
  end
end
