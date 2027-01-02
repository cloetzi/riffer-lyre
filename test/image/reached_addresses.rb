# frozen_string_literal: true

require "socket"

def reached?(target)
  host, _, port = target.rpartition(":")
  Socket.tcp(host, port, connect_timeout: 2, resolv_timeout: 2) { true }
rescue SystemCallError, SocketError
  false
end

reached = ARGV.map { |target| Thread.new { target if reached?(target) } }.filter_map(&:value)
puts("reached #{reached.join(" ")}")
