# frozen_string_literal: true

require "securerandom"

class Lyre::Conversation
  SECONDS_PER_HOUR = 3600
  TOO_LONG = "The conversation got too long for the model. It goes on with only its last messages."
  STILL_TOO_LONG = "That is still too long for the model. The next message starts without the earlier ones."
  BROKEN_OFF = "The answer to this message broke off: \"%s\"\n" \
    "What was already done for it is above. Go on from there and answer it."

  # @dynamic id
  attr_reader :id

  def initialize(id:, agent:, sessions:, clock:, on_turn: -> (_messages, _stop_reason, _seconds) { })
    @id = id
    @agent = agent
    @sessions = sessions
    @clock = clock
    @on_turn = on_turn
    @messages = []
    @definitions = {}
    @told = []
    @down = []
  end

  def turn(prompt, output, stopped:, again: false)
    @stopped = stopped
    reported do
      prepare_episode unless @carried
      @prompt = again ? repeated(prompt) : prompt
      answer(@prompt.text, NotedOutput.new(output) { |line| note(line) })
    end
  end

  def note(line)
    id = episode
    return unless id

    entry = Lyre::State::Transcript.note(id, @sessions, line, clock: @clock)
    carried = @carried
    @carried = [*carried, entry] if carried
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

    entries = saved
    tools_ran = @messages.any?(Riffer::Messages::Tool)
    next_episode(tools_ran ? entries : Lyre::History.before_last_turn(entries, messages: @messages.size))
    output.notice(TOO_LONG)
    tools_ran ? stop_reason : repeat(text, output)
  end

  def episode = @episode ||= @sessions.latest_episode(@id)&.id

  def prepare_episode
    entries = saved
    next_episode(entries) if entries.empty? || quiet_since?(Lyre::State::Transcript.last_at(entries))
  end

  def repeated(prompt)
    ref = prompt.ref
    return prompt unless ref

    carried = @carried
    turn = Lyre::History.turn_of(carried || saved, ref)
    if carried
      @carried = carried - turn
    elsif turn.size > 1
      text = format(BROKEN_OFF, prompt.text)
      return Lyre::Prompt.new(text:, source: "lyre", ref: nil, said: nil)
    elsif turn.any?
      withdraw(ref)
    end

    prompt
  end

  def withdraw(ref)
    close
    Lyre::State::Transcript.withdraw(episode.to_s, @sessions, ref, clock: @clock)
  end

  def quiet_since?(time)
    @clock.call - time > @agent.episodes.idle_hours * SECONDS_PER_HOUR
  end

  def saved
    id = episode
    id ? Lyre::State::Transcript.standing(@sessions.read(id)) : []
  end

  def next_episode(entries)
    close
    @carried = entries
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
      next_episode([])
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
    carried = @carried
    runtime = carried ? start_episode(carried, mcp) : runtime_from(@episode, saved, mcp)
    Lyre::State::Transcript.record(runtime, @sessions, prompt: -> { @prompt }, clock: @clock)
    runtime.on_message do |message|
      @messages << message
      runtime.cancel if @stopped.call
    end

    runtime
  end

  def start_episode(entries, mcp)
    carried = Lyre::History.last_said(entries, @agent.episodes.carry_messages)
    runtime = runtime_from(SecureRandom.uuid_v7, carried, mcp)
    Lyre::State::Transcript.start(
      runtime,
      @sessions,
      conversation: @id,
      previous: @episode,
      carried:,
      clock: @clock
    )
    @carried = nil
    @episode = runtime.id
    runtime
  end

  def runtime_from(episode, entries, mcp)
    snapshot = Lyre::State::Transcript.snapshot(episode, entries)
    @agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, mcp:, snapshot:)
  end
end
