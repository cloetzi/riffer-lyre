# frozen_string_literal: true

require "lyre"
require "support/agreeing_host"

begin
  profile = Lyre::Profile.new(ARGV.fetch(0))
  env = ENV.to_h
  config = Lyre::Config.load(profile, env:)
  runtime = Lyre::Runtime.build(config, cwd: profile.path, extensions: [], host: AgreeingHost.new, env:)
  puts(runtime.ask("Hello?").content)
rescue Lyre::Invalid => e
  puts(e.message)
end
