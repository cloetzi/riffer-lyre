# frozen_string_literal: true

require "fileutils"
require "learning"
require "optparse"

times = 3
usage = OptionParser.new("Usage: bin/learn [--times N] PROFILE_DIR [CONVERSATION ...]") { |options|
  options.on("--times N", Integer, "How often each conversation runs (#{times})") { |given| times = given }
}
profile_dir, *names = usage.parse(ARGV)
abort(usage.help) unless profile_dir

known = Learning.conversations
unknown = names - known.map(&:name)
abort("no conversation #{unknown.join(", ")}; there are #{known.map(&:name).join(", ")}") if unknown.any?

$stdout.sync = true
folder = File.join("tmp", "learn", Time.now.strftime("%Y%m%d-%H%M%S-#{Process.pid}"))
FileUtils.mkdir_p(folder)
clock = Learning::Clock.new
clock.rule_dates
settings = Lyre::Config.read(Lyre::Profile.new(profile_dir)).settings
puts("#{settings.fetch("model")}, what was said is in #{folder}")

chosen = names.empty? ? known : known.select { |conversation| names.include?(conversation.name) }
runs = File.open(File.join(folder, "lyre.log"), "w") do |log|
  log.sync = true
  rehearsal = Learning::Rehearsal.new(settings, env: ENV.to_h, clock:, err: log)
  (1..times).to_a.product(chosen).map do |time, conversation|
    run = rehearsal.run(conversation) { |transcript|
      File.write(File.join(folder, "#{conversation.name}-#{time}.txt"), transcript)
    }
    puts(Learning::Report.run_line(run))
    run
  end
end

puts("", Learning::Report.table(runs))
