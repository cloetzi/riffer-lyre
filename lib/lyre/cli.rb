# frozen_string_literal: true

module Lyre::CLI
  extend self

  USAGE = <<~TEXT
    Usage: lyre check PROFILE_DIR
           lyre config PROFILE_DIR
           lyre ask [--dev] PROFILE_DIR QUESTION
           lyre chat [--dev] --state DIR PROFILE_DIR
           lyre login --state DIR PROFILE_DIR
           lyre serve [--dev] --state DIR PROFILE_DIR
           lyre backup --state DIR PROFILE_DIR > FILE
           lyre restore --state DIR PROFILE_DIR < FILE
           lyre learned --state DIR [log | undo ID]
           lyre mcp login [SERVER] --state DIR PROFILE_DIR
           lyre mcp logout SERVER --state DIR PROFILE_DIR
  TEXT

  CHANGE = /\A\d+\z/

  def start(arguments, input:, out:, err:, env:)
    command, *rest = arguments
    case command
    when nil
      refuse("no command given", err)
    when "check"
      check(rest, out:, err:, env:)
    when "config"
      config(rest, out:, err:, env:)
    when "ask"
      ask(rest, out:, err:, env:)
    when "chat"
      with_state_dir("chat", rest, err) do |profile, state_dir, dev|
        Lyre::CLI::Chat.call(profile, state_dir, dev:, input:, out:, err:, env:)
      end

    when "login"
      with_state_dir("login", rest, err) do |profile, state_dir, _dev|
        start_sidecar = Lyre::CLI::Login::START_SIDECAR
        Lyre::CLI::Login.call(profile, state_dir, start_sidecar:, input:, out:, err:, env:)
      end

    when "serve"
      with_state_dir("serve", rest, err) do |profile, state_dir, dev|
        Lyre::CLI::Serve.call(
          profile,
          state_dir,
          open_channel: Lyre::CLI::Serve::OPEN_CHANNEL,
          dev:,
          out:,
          err:,
          env:
        )
      end

    when "backup"
      with_state_dir("backup", rest, err) do |profile, state_dir, _dev|
        Lyre::CLI::Backup.call(profile, state_dir, out:, err:, env:)
      end

    when "restore"
      with_state_dir("restore", rest, err) do |profile, state_dir, _dev|
        Lyre::CLI::Restore.call(profile, state_dir, input:, out:, err:, env:)
      end

    when "learned"
      learned(rest, out:, err:)
    when "mcp"
      mcp(rest, input:, out:, err:, env:)
    else
      refuse("unknown command #{command.inspect}", err)
    end
  end

  private

  def check(arguments, out:, err:, env:)
    misuse = folder_misuse("check", arguments)
    return refuse(misuse, err) if misuse

    profile_dir = arguments.fetch(0)
    result = Lyre::Config.check(Lyre::Profile.new(profile_dir))
    if result.problems.any?
      err.puts(result.problems)
      return 1
    end

    unset = result.variables.reject { |name| Lyre::Config::SecretFiles.source(name, env) }
    out.puts(unset.map { |name| "note: environment variable #{name} is not set" })
    out.puts(result.notes.map { |note| "note: #{note}" })
    out.puts("#{profile_dir} is valid")
    0
  end

  def config(arguments, out:, err:, env:, now: Time.now)
    misuse = folder_misuse("config", arguments)
    return refuse(misuse, err) if misuse

    written = Lyre::Config.read(Lyre::Profile.new(arguments.fetch(0)))
    out.puts(Lyre::Config::Report.lines(written, env:, now:))
    0
  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  end

  def ask(arguments, out:, err:, env:)
    flags, positional = arguments.partition { |argument| argument == "--dev" }
    misuse = ask_misuse(positional)
    return refuse(misuse, err) if misuse

    profile = Lyre::Profile.new(positional.fetch(0))
    Lyre::CLI::Ask.call(profile, positional.fetch(1), dev: flags.any?, out:, err:, env:)
  end

  def learned(arguments, out:, err:)
    state_dir, action = take_state_dir(arguments)
    return refuse("learned needs --state and a folder", err) unless state_dir

    command, id, *extra = action
    if command.nil?
      Lyre::CLI::Learned.list(state_dir, out:, err:)
    elsif action == ["log"]
      Lyre::CLI::Learned.log(state_dir, out:, err:)
    elsif command == "undo" && id&.match?(CHANGE) && extra.empty?
      Lyre::CLI::Learned.undo(state_dir, Integer(id, 10), out:, err:)
    else
      refuse("learned takes nothing, \"log\", or \"undo\" and the number of a change", err)
    end
  end

  def mcp(arguments, input:, out:, err:, env:)
    state_dir, (command, *names, profile_dir) = take_state_dir(arguments)
    return refuse("mcp needs --state and a folder", err) unless state_dir

    name, *extra = names
    known = command == "login" || (command == "logout" && name)
    if !known || profile_dir.nil? || extra.any?
      return refuse("mcp takes \"login\" or \"logout\", a server and one profile folder", err)
    end

    misuse = missing_folder(profile_dir)
    return refuse(misuse, err) if misuse

    profile = Lyre::Profile.new(profile_dir)
    if name.nil?
      Lyre::CLI::Mcp.list(profile, state_dir, out:, err:, env:)
    elsif command == "login"
      Lyre::CLI::Mcp.login(profile, state_dir, name, input:, out:, err:, env:)
    else
      Lyre::CLI::Mcp.logout(profile, state_dir, name, out:, err:, env:)
    end
  end

  def with_state_dir(command, arguments, err)
    flags, valued = arguments.partition { |argument| argument == "--dev" }
    state_dir, positional = take_state_dir(valued)
    return refuse("#{command} needs --state and a folder", err) unless state_dir

    misuse = folder_misuse(command, positional)
    return refuse(misuse, err) if misuse

    yield(Lyre::Profile.new(positional.fetch(0)), state_dir, flags.any?)
  end

  def take_state_dir(arguments)
    option = arguments.index("--state")
    return [nil, arguments] unless option

    [arguments[option + 1], arguments.take(option) + arguments.drop(option + 2)]
  end

  def folder_misuse(command, arguments)
    profile_dir, *extra = arguments
    return "#{command} takes one profile folder" if profile_dir.nil? || extra.any?

    missing_folder(profile_dir)
  end

  def ask_misuse(arguments)
    profile_dir, question, *extra = arguments
    if profile_dir.nil? || question.nil? || question.strip.empty? || extra.any?
      return "ask takes one profile folder and one question"
    end

    missing_folder(profile_dir)
  end

  def missing_folder(profile_dir)
    "no such folder: #{profile_dir.inspect}" unless Dir.exist?(profile_dir)
  end

  def refuse(reason, err)
    err.puts("lyre: #{reason}", USAGE)
    2
  end
end
