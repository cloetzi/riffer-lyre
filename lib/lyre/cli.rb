# frozen_string_literal: true

module Lyre::CLI
  extend self

  USAGE = <<~TEXT
    Usage: lyre check PROFILE_DIR
           lyre config PROFILE_DIR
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
    else
      refuse("unknown command #{command.inspect}", err)
    end
  end

  private

  def check(arguments, out:, err:, env:)
    misuse = folder_misuse("check", arguments)
    return refuse(misuse, err) if misuse

    profile_dir = arguments.fetch(0)
    result = Lyre::Config.check(profile_dir)
    if result.problems.any?
      err.puts(result.problems)
      return 1
    end

    unset = result.variables.reject { |name| Lyre::Config::Secrets.set?(name, env) }
    out.puts(unset.map { |name| "note: environment variable #{name} is not set" })
    out.puts("#{profile_dir} is valid")
    0
  end

  def config(arguments, out:, err:, env:)
    misuse = folder_misuse("config", arguments)
    return refuse(misuse, err) if misuse

    out.puts(Lyre::Config::Report.lines(Lyre::Config.read(arguments.fetch(0)), env:))
    0
  rescue Lyre::Config::Invalid => e
    err.puts(e.message)
    1
  end

  def folder_misuse(command, arguments)
    profile_dir, *extra = arguments
    return "#{command} takes one profile folder" if profile_dir.nil? || extra.any?

    "no such folder: #{profile_dir.inspect}" unless Dir.exist?(profile_dir)
  end

  def refuse(reason, err)
    err.puts("lyre: #{reason}", USAGE)
    2
  end
end
