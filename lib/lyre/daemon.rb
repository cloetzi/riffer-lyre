# frozen_string_literal: true

module Lyre::Daemon
  def self.run(routers, background, stopping:)
    broken = -> (problem) { stopping << problem }
    routers.each { |router| router.start(broken:) }
    background.start(broken:)
    stopping.pop
  ensure
    routers.each(&:stop)
    background.close
    routers.map { |router| Thread.new { router.close } }.each(&:join)
  end
end
