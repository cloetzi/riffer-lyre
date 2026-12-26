# frozen_string_literal: true

require "io/console"

class Lyre::CLI::Login
  START_SIDECAR = lambda do |mode, settings, folder, env|
    Lyre::Channel::Matrix::Sidecar.start(mode, settings, folder:, env:)
  end

  def self.call(profile, state_dir, start_sidecar:, input:, out:, err:, env:)
    config = Lyre::Config.load(profile, env:)
    if config.channels.empty?
      raise(
        Lyre::Invalid,
        ["no channel is set under \"channels\", so there is nothing to sign in to"]
      )
    end

    Lyre::State.open(state_dir, profile:) do |state|
      config.channels.each do |channel|
        sidecar = start_sidecar.call("login", channel, state.channel_folder(channel.name), config.env)
        begin
          new(channel, sidecar, input:, out:).run
        ensure
          sidecar.close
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

  def initialize(channel, sidecar, input:, out:)
    @channel = channel
    @sidecar = sidecar
    @input = input
    @out = out
  end

  def run
    # @type var problem: String?
    problem = Lyre::Channel::Matrix::ENDED
    @sidecar.each_event do |event|
      case event.fetch("event")
      when "done"
        problem = nil
      when "failed"
        problem = event.fetch("problem")
      else
        follow(event)
      end
    end

    raise Lyre::Invalid, ["channel #{@channel.name}: #{problem}"] if problem
  end

  private

  def follow(event)
    case event.fetch("event")
    when "password_needed"
      @sidecar.write({"command" => "password", "password" => ask_password})
    when "identity_lost"
      @sidecar.write({"command" => "new_identity", "wanted" => new_identity?(event.fetch("user"))})
    when "signed_in"
      @out.puts("Signed in as #{event.fetch("user")}.")
    when "verification_needed"
      ask_to_verify(event.fetch("user"))
    when "compare"
      @sidecar.write({"command" => "compared", "same" => same?(event.fetch("emoji"))})
    when "verified"
      @out.puts("#{event.fetch("user")} is verified.")
    when "verification_failed"
      @out.puts("That did not work: #{event.fetch("problem")}. Start the verification again in the app.")
    else
      @out.puts(event.fetch("text"))
    end
  end

  def ask_password
    @out.print("Password of #{@channel.user}: ")
    @out.flush
    line = @input.tty? ? @input.noecho(&:gets) : @input.gets
    @out.puts
    line.to_s.chomp
  end

  def new_identity?(user)
    @out.puts(
      "#{user} already has an encryption identity, and its keys are not in the state folder.",
      "That is expected only after the state folder was lost, or restored without its keys.",
      "If another Lyre still uses this account, answer no, because it would stop working.",
      "With a new identity Lyre can use the account again:",
      "- Your chat app will warn you that the identity of #{user} changed. Accept that now, and never otherwise.",
      "- You compare emoji once more.",
      "- Lyre stays in its rooms, but can't read the messages from before."
    )
    yes?("Make a new identity?")
  end

  def ask_to_verify(user)
    @out.puts(
      "In your chat app, as #{user}: start an encrypted chat with #{@channel.user},",
      "open its profile there and choose to verify it by emoji. Waiting for that."
    )
  end

  def same?(emoji)
    shown = emoji.map { |one| "#{one.fetch("symbol")} #{one.fetch("name")}" }
    @out.puts(shown.join("  "))
    yes?("Does your app show the same emoji in the same order?")
  end

  def yes?(question)
    @out.print("#{question} [y/N] ")
    @out.flush
    @input.gets.to_s.strip.match?(/\Ay(?:es)?\z/i)
  end
end
