# frozen_string_literal: true

module Lyre::CLI
  extend self

  USAGE = "Usage: lyre check PROFILE_DIR"

  def start(arguments, out:, err:, env:)
    command, *rest = arguments
    case command
    when nil
      refuse("no command given", err)
    when "check"
      check(rest, out:, err:, env:)
    else
      refuse("unknown command #{command.inspect}", err)
    end
  end

  private

  def check(arguments, out:, err:, env:)
    profile_dir, *extra = arguments
    return refuse("check takes one profile folder", err) if profile_dir.nil? || extra.any?
    return refuse("no such folder: #{profile_dir.inspect}", err) unless Dir.exist?(profile_dir)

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

  def refuse(reason, err)
    err.puts("lyre: #{reason}", USAGE)
    2
  end
end
