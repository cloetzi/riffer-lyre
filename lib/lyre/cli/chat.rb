# frozen_string_literal: true

require "securerandom"

module Lyre::CLI::Chat
  extend self

  CONVERSATION = "terminal"

  def call(profile, state_dir, dev:, input:, out:, err:, env:, clock: -> { Time.now })
    Lyre::State.open(state_dir, profile:) do |state|
      Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: dev) do |agent|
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
          clock:
        )
        if env["LYRE_RICH"] == "1" && input.tty? && out.tty?
          converse_rich(conversation, background, input, out, clock:, log:)
        else
          converse(conversation, background, input, Lyre::CLI::Terminal.new(out:, err:), clock:, log:)
        end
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

  def converse(conversation, background, input, output, clock:, log:)
    reader = Thread.current
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = Lyre::Actor.new(conversation, background:, log:, broken:)
    begin
      background.start(broken:)
      ended = until_left(actor, output) { post_lines(actor, input, output, clock) }
      until_left(actor, output) { actor.finish } if ended
    ensure
      background.close
      actor.close
    end
  end

  def converse_rich(conversation, background, input, out, clock:, log:)
    theme = Riffer::Rig::Terminal::Theme.for(out)
    frame = Riffer::Rig::Terminal::Frame.new(io: out, theme:, loading: true)
    pipeline = Riffer::Rig::Terminal::KeyPipeline.new(input:, output: out)
    console = Riffer::Rig::Terminal::Console.new(
      frame:,
      pipeline:,
      loading: Riffer::Rig::Terminal::Loading.new(frame:, random: Random.new),
      idle: Riffer::Rig::Terminal::IdleTicker.new(footer: frame)
    )
    output = Lyre::CLI::RichTerminal.new(frame:, theme:)

    console.start

    reader = Thread.current
    broken = -> (problem) { reader.raise Lyre::Invalid, [problem] }
    actor = Lyre::Actor.new(conversation, background:, log:, broken:)
    begin
      background.start(broken:)
      rich_input_loop(actor, pipeline, frame, output, clock)
      actor.finish
    ensure
      console.stop
      background.close
      actor.close
    end
  end

  def rich_input_loop(actor, pipeline, frame, output, clock)
    editor = Riffer::Rig::Terminal::LineEditor.new
    frame.input(editor)

    while (key = pipeline.keys.pop)
      case key.name
      when :ctrl_c
        break unless actor.stop(output)
      when :ctrl_d
        break if editor.text.empty?

        editor = editor.press(key)
        frame.input(editor)
      when :enter
        line = editor.text
        editor = editor.submit
        frame.input(editor)
        next if line.scrub.strip.empty?

        actor.post(Lyre::TimeStamp.owner_prompt(line, sent_at: clock.call, ref: SecureRandom.uuid_v7), output)
      else
        editor = editor.press(key)
        frame.input(editor)
      end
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
