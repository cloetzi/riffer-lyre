# frozen_string_literal: true

require "securerandom"

module Lyre::CLI::Chat
  extend self

  CONVERSATION = "terminal"

  def call(profile, state_dir, dev:, input:, out:, err:, env:, clock: -> { Time.now })
    output = Lyre::CLI::Terminal.new(out:, err:)
    talk(profile, state_dir, dev:, input:, output:, err:, env:, clock:)
  end

  def talk(profile, state_dir, dev:, input:, output:, err:, env:, clock:)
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

        converse(conversation, attachments, background, input, output, clock:, log:)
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

  def converse(conversation, attachments, background, input, output, clock:, log:)
    reader = Thread.current
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = Lyre::Actor.new(conversation, attachments:, background:, log:, broken:)
    begin
      background.start(broken:)
      ended = until_left(actor, output) { post_lines(actor, input, output, clock) }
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

  def post_lines(actor, input, output, clock)
    input.each_line(chomp: true) do |line|
      next if line.scrub.strip.empty?

      actor.post(Lyre::TimeStamp.owner_prompt(line, sent_at: clock.call, ref: SecureRandom.uuid_v7), output)
    end
  end
end
