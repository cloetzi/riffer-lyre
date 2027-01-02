# frozen_string_literal: true

require "securerandom"

module Lyre::CLI::Chat
  extend self

  CONVERSATION = "terminal"

  def call(profile, state_dir, dev:, input:, out:, err:, env:, clock: -> { Time.now })
    rich = env["LYRE_RICH"] == "1" && input.tty? && err.tty? && Riffer::Rig::Terminal::Frame.measure(out)
    return talk_richly(profile, state_dir, dev:, input:, out:, env:, clock:) if rich

    output = Lyre::CLI::Terminal.new(out:, err:)
    talk(profile, state_dir, dev:, lines: input.each_line(chomp: true), output:, err:, env:, clock:)
  end

  def talk(profile, state_dir, dev:, lines:, output:, err:, env:, clock:)
    Lyre::State.open(state_dir, profile:) do |state|
      sign_ins = state.sign_ins
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev, sign_ins:) do |agent|
        err.puts("fingerprint #{agent.fingerprint}")
        conversations = state.conversations(settings: agent.episodes, fingerprint: agent.fingerprint, clock:)
        log = -> (line) { err.puts(line) }
        state.keep_profile_skills(agent.profile_skills)
        learned = state.learned(clock:)
        reviews = Lyre::Review::Source.new(conversations:, sessions: state.sessions, learned:, agent:, clock:)
        background = Lyre::Background.new(conversations, [reviews], clock:, log:)
        conversation = Lyre::Conversation.new(
          agent:,
          episodes: conversations.episodes(CONVERSATION),
          learned:,
          forgetting: Lyre::Forgetting.new(state.eraser, conversations),
          news: conversations.news(CONVERSATION),
          offers: conversations.offers(CONVERSATION),
          approvals: state.approvals,
          photos: Lyre::Photos.new(conversations.media, shown: agent.images?),
          clock:
        )
        attachments = Lyre::Attachments
          .new(
            CONVERSATION,
            conversations,
            images: agent.images?,
            speech: agent.speech
          ) do |_reference, _stopped|
            raise Lyre::Channel::AttachmentGone, "the terminal has no attachments"
          end

        converse(conversation, attachments, background, lines, output, clock:, log:)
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

  def talk_richly(profile, state_dir, dev:, input:, out:, env:, clock:)
    theme = Riffer::Rig::Terminal::Theme.for(out, no_color: env.key?("NO_COLOR"))
    frame = Riffer::Rig::Terminal::Frame.new(io: out, theme:, loading: true)
    pipeline = Riffer::Rig::Terminal::KeyPipeline.new(input:, output: out)
    console = Riffer::Rig::Terminal::Console.new(
      frame:,
      pipeline:,
      loading: Riffer::Rig::Terminal::Loading.new(frame:, random: Random.new),
      idle: Riffer::Rig::Terminal::IdleTicker.new(footer: frame)
    )
    renderer = Riffer::Rig::Terminal::Renderer.new(io: console, theme:, width: -> { frame.width })
    output = Lyre::CLI::RichTerminal.new(frame:, renderer:, theme:)
    reader = Thread.current
    keyboard = Lyre::CLI::Keyboard.new(
      keys: pipeline.keys,
      frame:,
      renderer:,
      interrupt: -> { reader.raise Interrupt }
    )
    begin
      console.start
      talk(profile, state_dir, dev:, lines: keyboard, output:, err: output, env:, clock:)
    ensure
      keyboard.close
      console.stop
    end
  end

  def converse(conversation, attachments, background, lines, output, clock:, log:)
    reader = Thread.current
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = Lyre::Actor.new(conversation, attachments:, background:, log:, broken:)
    begin
      background.start(broken:)
      ended = until_left(actor, output) { post_lines(actor, lines, output, clock) }
      until_left(actor, output) { actor.finish } if ended
    ensure
      background.close
      actor.close
    end
  end

  def until_left(actor, output)
    yield
    true
  rescue Interrupt
    retry if actor.stop(output)
    false
  end

  def post_lines(actor, lines, output, clock)
    lines.each do |line|
      next if line.scrub.strip.empty?

      actor.post(Lyre::TimeStamp.owner_prompt(line, sent_at: clock.call, ref: SecureRandom.uuid_v7), output)
    end
  end
end
