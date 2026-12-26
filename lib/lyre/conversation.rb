# frozen_string_literal: true

require "securerandom"

class Lyre::Conversation
  SECONDS_PER_HOUR = 3600
  TOO_LONG = "The conversation got too long for the model. It goes on with only its last messages."
  STILL_TOO_LONG = "That is still too long for the model. The next message starts without the earlier ones."

  # @dynamic id
  attr_reader :id

  def initialize(id:, agent:, sessions:, clock:)
    @id = id
    @agent = agent
    @sessions = sessions
    @clock = clock
  end

  def turn(text, output, stopped:)
    @stopped = stopped
    prepare_episode unless @carried
    stop_reason = attempt(text, output)
    return stop_reason unless stop_reason == :context_window

    output.notice(TOO_LONG)
    earlier, last_turn = Lyre::History.split_last_turn(messages_in(saved))
    if Lyre::History.tools_ran?(last_turn)
      next_episode(earlier + last_turn)
      return stop_reason
    end

    next_episode(earlier)
    repeat(text, output)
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

  def prepare_episode
    @episode ||= @sessions.latest_episode(@id)&.id
    entries = saved
    next_episode(messages_in(entries)) if entries.empty? || quiet_since?(Lyre::State::Transcript.last_at(entries))
  end

  def quiet_since?(time)
    @clock.call - time > @agent.episodes.idle_hours * SECONDS_PER_HOUR
  end

  def saved
    episode = @episode
    episode ? @sessions.read(episode) : []
  end

  def messages_in(entries) = Lyre::State::Transcript.messages_in(entries)

  def next_episode(messages)
    close
    @carried = Lyre::History.last_said(messages, @agent.episodes.carry_messages)
  end

  def attempt(text, output)
    Lyre::Turn.call(@runtime ||= build_runtime, text, output)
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

  def build_runtime
    carried = @carried
    runtime = carried ? start_episode(carried) : runtime_from(@episode, saved)
    Lyre::State::Transcript.record(runtime, @sessions, clock: @clock)
    runtime.on_message { runtime.cancel if @stopped.call }
    runtime
  end

  def start_episode(carried)
    runtime = runtime_from(SecureRandom.uuid_v7, carried)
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

  def runtime_from(episode, entries)
    snapshot = Lyre::State::Transcript.snapshot(episode, entries)
    @agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, snapshot:)
  end
end
