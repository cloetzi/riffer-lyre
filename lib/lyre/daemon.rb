# frozen_string_literal: true

module Lyre::Daemon
  STOP_CHECK_SECONDS = 0.1

  def self.run(routers, background, jobs, stopping:)
    broken = -> (problem) { stopping << problem }
    return stopping.pop unless connected?(routers, broken, stopping)

    background.start(broken:)
    jobs.start(broken:)
    stopping.pop
  ensure
    routers.each(&:stop)
    jobs.close
    background.close
    routers.map { |router| Thread.new { router.close } }.each(&:join)
  end

  def self.connected?(routers, broken, stopping)
    connecting = Thread.new { routers.each { |router| router.start(broken:) } }
    connecting.report_on_exception = false
    connecting.join(STOP_CHECK_SECONDS) while connecting.alive? && stopping.empty?
    connected = !connecting.alive?
    connecting.kill.join
    connected
  end

  private_class_method :connected?
end
