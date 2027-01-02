# frozen_string_literal: true

require "lyre"
require "support/agreeing_host"

begin
  profile = Lyre::Profile.new(ARGV.fetch(0))
  Lyre::Agent.open(profile, env: ENV.to_h, clock: Lyre::CLI::Ask::CLOCK, allow_writable: true) do |agent|
    puts(agent.build_runtime(host: AgreeingHost.new, episode: nil).ask("Hello?").content)
  end

rescue Lyre::Invalid => e
  puts(e.message)
end
