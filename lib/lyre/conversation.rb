# frozen_string_literal: true

require "securerandom"

class Lyre::Conversation
  TOO_LONG = "The conversation got too long for the model. It goes on with only its last messages."
  STILL_TOO_LONG = "That is still too long for the model. The next message starts without the earlier ones."
  BROKEN_OFF = "The answer to this message broke off: \"%s\"\n" \
    "What was already done for it is above. Go on from there and answer it."

  def initialize(agent:, episodes:, clock:, on_turn: -> (_messages, _stop_reason, _seconds) { })
    @agent = agent
    @episodes = episodes
    @clock = clock
    @on_turn = on_turn
    @messages = []
    @definitions = {}
    @told = []
    @down = []
  end

  def id = @episodes.conversation

  def turn(prompt, output, stopped:, again: false)
    @stopped = stopped
    reported do
      end_episode
      @prompt = again ? repeated(prompt) : prompt
      answer(@prompt.text, NotedOutput.new(output) { |line| note(line) })
    end
  end

  def note(line) = @episodes.note(line)

  def say(text, job:)
    end_episode
    start_episode(@agent.mcp).close unless @episodes.open?
    close
    @episodes.say(text, job:)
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

  def reported
    @messages = []
    began = @clock.call
    # @type var stop_reason: Symbol?
    stop_reason = :failed
    begin
      stop_reason = yield
    ensure
      @on_turn.call(@messages, stop_reason, @clock.call - began)
    end
  end

  def answer(text, output)
    stop_reason = attempt(text, output)
    return stop_reason unless stop_reason == :context_window

    entries = @episodes.entries
    tools_ran = @messages.any?(Riffer::Messages::Tool)
    close_episode("full", tools_ran ? entries : Lyre::History.before_last_turn(entries, messages: @messages.size))
    output.notice(TOO_LONG)
    tools_ran ? stop_reason : repeat(text, output)
  end

  def end_episode
    reason = @episodes.over
    close_episode(reason, @episodes.entries) if reason
  end

  def close_episode(reason, carry)
    close
    @episodes.close(reason, carry:)
  end

  def repeated(prompt)
    ref = prompt.ref
    return prompt unless ref

    entries = @episodes.entries
    turn = Lyre::History.turn_of(entries, ref)
    if !@episodes.open?
      @episodes.carry(entries - turn)
    elsif turn.size > 1
      text = format(BROKEN_OFF, prompt.text)
      return Lyre::Prompt.new(text:, source: "lyre", ref: nil, said: nil)
    elsif turn.any?
      close
      @episodes.withdraw(ref)
    end

    prompt
  end

  def attempt(text, output)
    mcp = @agent.mcp
    runtime = runtime_with(mcp)
    tell_missing(mcp, output)
    Lyre::Turn.call(runtime, text, output)
  rescue Riffer::Error, OpenAI::Errors::APIStatusError => e
    raise unless Lyre::FullContext.reported_by?(e)

    :context_window
  end

  def repeat(text, output)
    stop_reason = attempt(text, output)
    if stop_reason == :context_window
      output.notice(STILL_TOO_LONG)
      close_episode("full", [])
    end

    stop_reason
  end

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
    runtime = @episodes.open? ? runtime_from(@episodes.id, @episodes.entries, mcp) : start_episode(mcp)
    runtime.on_message do |message|
      @episodes.save(message, @prompt)
      @messages << message
      runtime.cancel if @stopped.call
    end

    runtime
  end

  def start_episode(mcp)
    carried = @episodes.carried
    runtime = runtime_from(SecureRandom.uuid_v7, carried, mcp)
    @episodes.start(runtime, carried)
    runtime
  end

  def runtime_from(episode, entries, mcp)
    snapshot = Lyre::State::Transcript.snapshot(episode, entries)
    @agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, mcp:, snapshot:)
  end
end
