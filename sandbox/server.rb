# frozen_string_literal: true

require "socket"

require_relative "lib/sandbox"

abort("usage: ruby sandbox/server.rb HOST PORT WORKSPACES TEMPORARY [PROCESSES]") unless ARGV.size.between?(4, 5)

host, port, workspaces, temporary, processes = ARGV
folders = Sandbox::Folders.new(workspaces.to_s)
memory = RUBY_PLATFORM.include?("linux") ? Sandbox::Evaluator::MEMORY : nil
evaluator = Sandbox::Evaluator.new(temporary.to_s, env: ENV.to_h, memory:, processes: processes&.to_i)
listener = TCPServer.new(host.to_s, port.to_i)
puts("listening on port #{listener.local_address.ip_port}")
$stdout.flush
begin
  Sandbox::Server.new(Sandbox::Workspaces.new(folders, evaluator)).serve(listener)
rescue SignalException
  exit
ensure
  evaluator.close
end
