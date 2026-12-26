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
        channels = agent.channels.to_h do |settings|
          [settings, open_channel.call(settings, state.channel_folder(settings.name), agent.env, log)]
        end

        err.puts("fingerprint #{agent.fingerprint}", agent.missing)
        conversations = state.conversations(settings: agent.episodes, fingerprint: agent.fingerprint, clock: CLOCK)
        background = Lyre::Background.new(conversations, [], clock: CLOCK, log:)
        routers = channels.map do |settings, channel|
          turn_log = Lyre::Daemon::TurnLog.new(
            out,
            profile: profile.name,
            fingerprint: agent.fingerprint,
            channel: settings.name,
            model: agent.model(Lyre::Config::CHAT)
          )
          build_router(settings, channel, state.journal(settings.name), background, log:) do |id|
            Lyre::Conversation.new(
              agent:,
              episodes: conversations.episodes(id),
              clock: CLOCK,
              on_turn: -> (messages, stop_reason, seconds) { turn_log.write(messages, stop_reason, seconds) }
            )
          end
        end

        problem = until_signalled { |stopping| Lyre::Daemon.run(routers, background, stopping:) }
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

  def build_router(settings, channel, journal, background, log:)
    Lyre::Daemon::Router.new(channel, journal, allowed: settings.allowed, clock: CLOCK, log:) do |room, broken|
      conversation = yield("#{settings.name}:#{room}")
      Lyre::Actor.new(conversation, background:, log:, broken:, close_seconds: CLOSE_SECONDS)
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
