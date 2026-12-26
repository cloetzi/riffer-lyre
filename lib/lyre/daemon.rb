# frozen_string_literal: true

module Lyre::Daemon
  def self.run(routers, stopping:)
    routers.each { |router| router.start(broken: -> (problem) { stopping << problem }) }
    stopping.pop
  ensure
    routers.each(&:stop)
    routers.map { |router| Thread.new { router.close } }.each(&:join)
  end
end
