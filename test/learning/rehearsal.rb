# frozen_string_literal: true

require "support/matrix_settings"
require "support/profile_folder"
require "time"
require "tmpdir"

class Learning::Rehearsal
  TIME_ZONE = "Europe/Zurich"
  MODEL_SETTINGS = %w[model reasoning models providers max_steps].freeze
  PERSONA = "You are Lyre, a personal assistant. Answer in one or two short sentences."

  def initialize(settings, env:, clock:, err:)
    @settings = settings.slice(*MODEL_SETTINGS)
    @env = env
    @clock = clock
    @err = err
    freeze
  end

  def run(conversation)
    began = @clock.seconds
    broken = nil
    failures = {}
    begin
      failures = call(conversation) { |result|
        yield(Learning::Report.transcript(result, conversation.read))
        conversation.checks.transform_values { |check| Learning::Checks.failure(check, result) }.compact
      }
    rescue Learning::Owner::NoAnswer => e
      broken = e.message
    end

    Learning::Report::Run.new(conversation:, failures:, broken:, seconds: @clock.seconds - began)
  end

  def call(conversation)
    tools = Learning::Tools.start(conversation.answers)
    folder = profile_folder(tools.url)
    Dir.mktmpdir do |dir|
      state_dir = File.join(dir, "state")
      Lyre::TimeZone.use(TIME_ZONE) { yield(talk(conversation, Lyre::Profile.new(folder.path), state_dir)) }
    end

  ensure
    folder&.remove
    tools&.stop
  end

  private

  def profile_folder(url)
    folder = ProfileFolder.new(name: "learning")
    folder.write("AGENTS.md", PERSONA)
    folder.write_settings(
      @settings.merge(
        "timezone" => TIME_ZONE,
        "channels" => {"matrix" => MatrixSettings::WRITTEN},
        "mcp" => {"servers" => {"home" => {"url" => url, "insecure_http" => true, "tools" => {"allow" => ["*"]}}}}
      )
    )
    folder
  end

  def talk(conversation, profile, state_dir)
    owner = Learning::Owner.new(Lyre::State::Sessions.new(File.join(state_dir, "runtime", "sessions"), nil))
    conversation.chats.each do |chat|
      @clock.set(Time.parse(chat.at))
      owner.says(chat.says)
      status = Lyre::CLI::Chat.talk(
        profile,
        state_dir,
        dev: true,
        input: owner,
        output: owner,
        err: @err,
        env: @env,
        clock: @clock
      )
      raise Learning::Owner::NoAnswer, "lyre chat ended with #{status}" unless status.zero?
    end

    Learning::Result.new(state_dir, owner.exchanges, clock: @clock)
  end
end
