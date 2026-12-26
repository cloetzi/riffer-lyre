# frozen_string_literal: true

module Lyre::CLI::Serve
  extend self

  SIGNALS = %w[TERM INT].freeze
  CLOSE_SECONDS = 20
  CLOCK = -> { Time.now }

  def call(profile, state_dir, channels:, dev:, out:, err:, env:)
    Lyre::State.open(state_dir, profile:) do |state|
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev) do |agent|
        problems = channel_problems(agent.channels, channels)
        raise Lyre::Invalid, problems if problems.any?

        err.puts("fingerprint #{agent.fingerprint}", agent.missing)
        used = channels.slice(*agent.channels.map(&:name))
        turn_logs = used.to_h do |name, _channel|
          turn_log = Lyre::Daemon::TurnLog.new(
            out,
            profile: profile.name,
            fingerprint: agent.fingerprint,
            channel: name
          )
          [name, turn_log]
        end

        router = build_router(agent, state.sessions, used, turn_logs, log: -> (line) { err.puts(line) })
        until_signalled { |stopping| Lyre::Daemon.run(used.values, router, stopping:) }
      end
    end

    0
  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  private

  def channel_problems(configured, available)
    return ["no channel is set under \"channels\", so nobody could write to Lyre"] if configured.empty?

    (configured.map(&:name) - available.keys).map { |name| "channel \"#{name}\" is not part of this version of Lyre" }
  end

  def build_router(agent, sessions, channels, turn_logs, log:)
    Lyre::Daemon::Router.new(agent.channels.to_h { |channel| [channel.name, channel.allowed] }, log:) do |name, room|
      conversation = Lyre::Conversation.new(
        id: Lyre::Channel.conversation_id(name, room),
        agent:,
        sessions:,
        clock: CLOCK,
        on_turn: -> (messages, stop_reason, seconds) { turn_logs.fetch(name).write(messages, stop_reason, seconds) }
      )
      output = Lyre::Daemon::RoomOutput.new(channels.fetch(name), room)
      Lyre::Actor.new(conversation, output:, log:, close_seconds: CLOSE_SECONDS)
    end
  end

  def until_signalled
    stopping = Thread::Queue.new
    previous = SIGNALS.to_h { |signal| [signal, Signal.trap(signal) { stopping << signal }] }
    begin
      yield(stopping)
    ensure
      previous.each { |signal, handler| Signal.trap(signal, handler) }
    end
  end
end
