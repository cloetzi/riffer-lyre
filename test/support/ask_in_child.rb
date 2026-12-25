# frozen_string_literal: true

require "lyre"
require "support/agreeing_host"

begin
  profile_dir = ARGV.fetch(0)
  env = ENV.to_h
  config = Lyre::Config.load(profile_dir, env:)
  runtime = Lyre::Runtime.build(config, profile_dir:, extensions: [], host: AgreeingHost.new, env:)
  puts(runtime.ask("Hello?").content)
rescue Lyre::Runtime::Invalid => e
  puts(e.message)
end
