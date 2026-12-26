# frozen_string_literal: true

module Lyre::Daemon
  def self.run(routers, background, jobs, stopping:)
    broken = -> (problem) { stopping << problem }
    routers.each { |router| router.start(broken:) }
    background.start(broken:)
    jobs.start(broken:)
    stopping.pop
  ensure
    routers.each(&:stop)
    jobs.close
    background.close
    routers.map { |router| Thread.new { router.close } }.each(&:join)
  end
end
