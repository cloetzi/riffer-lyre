# frozen_string_literal: true

require "securerandom"

module Lyre::CLI::Chat
  extend self

  CONVERSATION = "terminal"

  def call(profile, state_dir, dev:, input:, out:, err:, env:, clock: -> { Time.now })
    Lyre::State.open(state_dir, profile:) do |state|
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev) do |agent|
        err.puts("fingerprint #{agent.fingerprint}")
        episodes = state.episodes(CONVERSATION, settings: agent.episodes, fingerprint: agent.fingerprint, clock:)
        converse(
          Lyre::Conversation.new(agent:, episodes:, clock:),
          input,
          Lyre::CLI::Terminal.new(out:, err:),
          err,
          clock
        )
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

  def converse(conversation, input, output, err, clock)
    reader = Thread.current
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = Lyre::Actor.new(conversation, log: -> (line) { err.puts(line) }, broken:)
    begin
      ended = until_left(actor, output) { post_lines(actor, input, output, clock) }
      until_left(actor, output) { actor.finish } if ended
    ensure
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
