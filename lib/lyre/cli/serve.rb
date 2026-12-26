# frozen_string_literal: true

module Lyre::CLI::Serve
  extend self

  SIGNALS = %w[TERM INT].freeze
  CLOSE_SECONDS = 20
  CLOCK = -> { Time.now }
  OPEN_CHANNEL = -> (settings, folder, env, log) { Lyre::Channel::Matrix.open(settings, folder:, env:, log:) }

  def call(profile, state_dir, open_channel:, dev:, out:, err:, env:)
    Lyre::State.open(state_dir, profile:) do |state|
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev) do |agent|
        if agent.channels.empty?
          raise Lyre::Invalid, ["no channel is set under \"channels\", so nobody could write to Lyre"]
        end

        log = -> (line) { err.puts(line) }
        channels = agent.channels.to_h do |channel|
          [channel.name, open_channel.call(channel, state.channel_folder(channel.name), agent.env, log)]
        end

        err.puts("fingerprint #{agent.fingerprint}", agent.missing)
        turn_logs = channels.to_h do |name, _channel|
          turn_log = Lyre::Daemon::TurnLog.new(
            out,
            profile: profile.name,
            fingerprint: agent.fingerprint,
            channel: name
          )
          [name, turn_log]
        end

        router = build_router(agent, state.sessions, channels, turn_logs, log:)
        problem = until_signalled { |stopping| Lyre::Daemon.run(channels.values, router, stopping:) }
        raise Lyre::Invalid, [problem] if problem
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

  def build_router(agent, sessions, channels, turn_logs, log:)
    Lyre::Daemon::Router.new(agent.channels.to_h { |channel| [channel.name, channel.allowed] }, log:) do |name, room|
      conversation = Lyre::Conversation.new(
        id: "#{name}:#{room}",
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
    previous = SIGNALS.to_h { |signal| [signal, Signal.trap(signal) { stopping << nil }] }
    begin
      yield(stopping)
    ensure
      previous.each { |signal, handler| Signal.trap(signal, handler) }
    end
  end
end
