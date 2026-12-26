# frozen_string_literal: true

module Lyre::Daemon
  def self.run(channels, router, stopping:)
    channels.each { |channel|
      channel.start(
        broken: lambda { |problem|
          stopping << problem
        }
      ) { |message| router.receive(message) }
    }
    stopping.pop
  ensure
    channels.each(&:stop)
    router.close
    channels.each(&:close)
  end
end
