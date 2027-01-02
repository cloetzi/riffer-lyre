# frozen_string_literal: true

require "fileutils"
require "json"
require "sandbox"
require "socket"
require "tmpdir"

class RunningSandbox
  attr_reader :workspaces, :port

  def initialize(run_seconds: 20, **)
    @folder = Dir.mktmpdir
    @workspaces = File.join(@folder, "workspaces")
    temporary = File.join(@folder, "temporary")
    FileUtils.mkdir([@workspaces, temporary])
    @evaluator = Sandbox::Evaluator.new(temporary, env: ENV.to_h, run_seconds:)
    folders = Sandbox::Folders.new(@workspaces)
    server = Sandbox::Server.new(Sandbox::Workspaces.new(folders, @evaluator), **)
    @listener = TCPServer.new("127.0.0.1", 0)
    @port = @listener.local_address.ip_port
    @thread = Thread.new { server.serve(@listener) }
  end

  def open = TCPSocket.new("127.0.0.1", @port)

  def write(line, bytes = "")
    connection = open
    connection.write(line, "\n", bytes)
    connection
  end

  def ask(request, bytes = "")
    connection = write(JSON.generate(request), bytes)
    connection.binmode.read.lines
  ensure
    connection&.close
  end

  def run(workspace, code)
    JSON.parse(ask({"request" => "run", "workspace" => workspace, "code" => code}).last)
  end

  def stop_listening
    @thread.kill.join
    @listener.close
  end

  def close
    stop_listening
    @evaluator.close
    FileUtils.remove_entry(@folder)
  end
end
