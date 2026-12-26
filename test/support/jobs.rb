# frozen_string_literal: true

module Jobs
  def self.build(name: "brief", cron: "30 7 * * *", quiet: false, prompt: "What is on today?")
    Lyre::Schedule::Job.new(name:, cron:, prompt:, channel: "matrix", timezone: "UTC", catch_up: 3600, quiet:)
  end
end
