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
        log = -> (line) { err.puts(line) }
        converse(Lyre::Conversations.new(agent, state, clock:, log:), lines, output, clock:)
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

  def converse(conversations, lines, output, clock:)
    reader = Thread.current
    background = conversations.background([])
    on_turn = -> (_messages, _stop_reason, _seconds, _approvals) { }
    close_seconds = Lyre::Actor::CLOSE_SECONDS
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = conversations
      .start(
        CONVERSATION,
        background:,
        on_turn:,
        broken:,
        close_seconds:,
        sends_files: false
      ) do |_reference, _stopped|
        raise Lyre::Channel::AttachmentGone, "the terminal has no attachments"
      end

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
