# frozen_string_literal: true

require "securerandom"

module Lyre::CLI::Chat
  extend self

  CONVERSATION = "terminal"

  def call(profile, state_dir, dev:, input:, out:, err:, env:, clock: -> { Time.now })
    Lyre::State.open(state_dir, profile:) do |state|
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev) do |agent|
        err.puts("fingerprint #{agent.fingerprint}")
        conversation = Lyre::Conversation.new(
          id: CONVERSATION,
          agent:,
          sessions: state.sessions,
          clock:
        )
        converse(conversation, input, Lyre::CLI::Terminal.new(out:, err:), err)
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

  def converse(conversation, input, output, err)
    reader = Thread.current
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = Lyre::Actor.new(conversation, log: -> (line) { err.puts(line) }, broken:)
    begin
      ended = until_left(actor, output) { post_lines(actor, input, output) }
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

  def post_lines(actor, input, output)
    input.each_line(chomp: true) do |line|
      next if line.scrub.strip.empty?

      actor.post(Lyre::Prompt.new(text: line, source: "owner", ref: SecureRandom.uuid_v7, said: nil), output)
    end
  end
end
