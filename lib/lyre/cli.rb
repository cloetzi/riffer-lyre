# frozen_string_literal: true

module Lyre::CLI
  extend self

  USAGE = <<~TEXT
    Usage: lyre check PROFILE_DIR
           lyre config PROFILE_DIR
           lyre ask [--dev] PROFILE_DIR QUESTION
  TEXT

  def start(arguments, out:, err:, env:)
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

    unset = result.variables.reject { |name| Lyre::Config::Secrets.set?(name, env) }
    out.puts(unset.map { |name| "note: environment variable #{name} is not set" })
    out.puts(result.notes.map { |note| "note: #{note}" })
    out.puts("#{profile_dir} is valid")
    0
  end

  def config(arguments, out:, err:, env:)
    misuse = folder_misuse("config", arguments)
    return refuse(misuse, err) if misuse

    out.puts(Lyre::Config::Report.lines(Lyre::Config.read(Lyre::Profile.new(arguments.fetch(0))), env:))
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
    writable = Lyre::Config::ReadOnly.first_writable(profile) if flags.empty?
    if writable
      err.puts(Lyre::Config::ReadOnly.problem(writable))
      return 1
    end

    Lyre::CLI::Ask.call(profile, positional.fetch(1), out:, err:, env:)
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
