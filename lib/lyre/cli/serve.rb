# frozen_string_literal: true

module Lyre::CLI::Serve
  extend self

  SIGNALS = %w[TERM INT].freeze
  CLOSE_SECONDS = 20
  CLOCK = -> { Time.now }
  OPEN_CHANNEL = -> (settings, folder, env, log) { Lyre::Channel::Matrix.open(settings, folder:, env:, log:) }

  def call(profile, state_dir, open_channel:, dev:, out:, err:, env:)
    Lyre::State.open(state_dir, profile:) do |state|
      sign_ins = state.sign_ins
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev, sign_ins:) do |agent|
        if agent.channels.empty?
          raise Lyre::Invalid, ["no channel is set under \"channels\", so nobody could write to Lyre"]
        end

        log = -> (line) { err.puts(line) }
        channels = agent.channels.to_h do |settings|
          [settings, open_channel.call(settings, state.channel_folder(settings.name), agent.env, log)]
        end

        err.puts("fingerprint #{agent.fingerprint}", agent.missing)
        conversations = state.conversations(settings: agent.episodes, fingerprint: agent.fingerprint, clock: CLOCK)
        state.keep_profile_skills(agent.profile_skills)
        learned = state.learned(clock: CLOCK)
        last_runs = state.last_runs
        approvals = state.approvals
        quiet_jobs, chat_jobs = agent.jobs.partition(&:quiet)

        turn_logs = channels.to_h { |settings, _channel|
          [settings.name, turn_log(out, profile, agent, settings.name)]
        }
        # @type var routers: Hash[String, Lyre::Daemon::Router]
        routers = {}
        reminders = Lyre::Daemon::Reminders.new(
          Lyre::Reminders.new(learned),
          last_runs,
          routers,
          on: agent.chat_jobs?,
          log:
        )
        quiet = Lyre::Daemon::QuietJobs
          .new(
            Lyre::Schedule::Timetable.new(last_runs) { quiet_jobs + reminders.quiet_jobs },
            last_runs,
            routers,
            clock: CLOCK,
            log:
          ) do |name|
            Lyre::SideTurn
              .new(
                agent,
                sessions: state.sessions,
                learned:,
                clock: CLOCK,
                on_turn: turn_logs.fetch(name)
              ) do |room|
                conversations.episodes(conversation_id(name, room)).carried
              end
          end

        reviews = Lyre::Review::Source.new(conversations:, sessions: state.sessions, learned:, agent:, clock: CLOCK)
        background = Lyre::Background.new(conversations, [quiet, reviews], clock: CLOCK, log:)
        channels.each do |settings, channel|
          name = settings.name
          journal = state.journal(name)
          routers[name] = build_router(settings, channel, journal, conversations, background, agent, log:) do |id|
            Lyre::Conversation.new(
              agent:,
              episodes: conversations.episodes(id),
              learned:,
              forgetting: Lyre::Forgetting.new(state.eraser, conversations),
              news: conversations.news(id),
              offers: conversations.offers(id),
              approvals:,
              photos: Lyre::Photos.new(conversations.media, shown: agent.images?),
              clock: CLOCK,
              on_turn: turn_logs.fetch(name)
            )
          end
        end

        jobs = Lyre::Daemon::Jobs.new(
          agent.jobs.map(&:name),
          Lyre::Schedule::Timetable.new(last_runs) { chat_jobs },
          last_runs,
          routers,
          reminders:,
          quiet:,
          background:,
          clock: CLOCK,
          log:
        )
        problem = until_signalled { |stopping| Lyre::Daemon.run(routers.values, background, jobs, stopping:) }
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

  def turn_log(out, profile, agent, channel)
    log = Lyre::Daemon::TurnLog.new(
      out,
      profile: profile.name,
      fingerprint: agent.fingerprint,
      channel:,
      model: agent.model(Lyre::Config::CHAT)
    )
    -> (messages, stop_reason, seconds, approvals) { log.write(messages, stop_reason, seconds, approvals) }
  end

  def conversation_id(channel, room) = "#{channel}:#{room}"

  def build_router(settings, channel, journal, conversations, background, agent, log:)
    Lyre::Daemon::Router.new(channel, journal, allowed: settings.allowed, clock: CLOCK, log:) do |room, broken|
      conversation = yield(conversation_id(settings.name, room))
      fetch = -> (reference, stopped) { channel.fetch_attachment(reference, stopped:) }
      images = agent.images?
      attachments = Lyre::Attachments.new(conversation.id, conversations, images:, speech: agent.speech, &fetch)

      Lyre::Actor.new(conversation, attachments:, background:, log:, broken:, close_seconds: CLOSE_SECONDS)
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
