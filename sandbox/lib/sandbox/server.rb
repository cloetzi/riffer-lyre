# frozen_string_literal: true

require "json"

class Sandbox::Server
  IDLE_SECONDS = 30 * 60
  CONNECTION_SECONDS = 30
  LONGEST_LINE = 1024 * 1024
  NOT_UNDERSTOOD = "The request is not one that the sandbox knows."

  def initialize(workspaces, idle_seconds: IDLE_SECONDS)
    @workspaces = workspaces
    @idle_seconds = idle_seconds
  end

  def serve(listener)
    loop do
      if listener.wait_readable(@idle_seconds)
        Thread.new(listener.accept) { |connection| handle(connection) }
      else
        @workspaces.end_values
      end
    end
  end

  private

  def handle(connection)
    connection.timeout = CONNECTION_SECONDS
    answer(connection, parse(connection.gets("\n", LONGEST_LINE).to_s))
  rescue SystemCallError, IOError => e
    warn("a request failed: #{e.class}")
  ensure
    connection.close
  end

  def parse(line)
    request = JSON.parse(line)
    request.is_a?(Hash) ? request : {}
  rescue JSON::ParserError
    {}
  end

  def answer(connection, request)
    kind = request["request"]
    return write(connection, @workspaces.reset_all) if kind == "reset_all"
    return keep(connection, request["workspaces"]) if kind == "keep"

    workspace, code, path = request.values_at("workspace", "code", "path").map { |text| text if text.is_a?(String) }
    return refuse(connection) unless workspace&.match?(Sandbox::Folders::NAME)
    return write(connection, @workspaces.reset(workspace)) if kind == "reset"
    return run(connection, workspace, code, request.fetch("files", [])) if kind == "run" && code
    return refuse(connection) unless path

    case kind
    when "put"
      put(connection, workspace, path, request["size"])
    when "get"
      found, bytes = @workspaces.read(workspace, path)
      write(connection, found, bytes)
    else
      refuse(connection)
    end
  end

  def keep(connection, names)
    known = names.is_a?(Array) && names.all? { |name| name.is_a?(String) && name.match?(Sandbox::Folders::NAME) }
    return refuse(connection) unless known

    kept = @workspaces.keep(names, connection)
    write(connection, kept) if kept
  end

  def run(connection, workspace, code, files)
    return refuse(connection) unless files.is_a?(Array) && files.all?(String)

    finished = @workspaces.run(workspace, code, connection, files:) { write(connection, {"event" => "started"}) }
    write(connection, finished) if finished
  end

  def put(connection, workspace, path, size)
    return refuse(connection) unless size.is_a?(Integer) && !size.negative?
    return refuse(connection, Sandbox::Folders::TOO_LARGE) if size > Sandbox::LARGEST_FILE

    bytes = connection.read(size).to_s
    write(connection, @workspaces.store(workspace, path, bytes)) if bytes.bytesize == size
  end

  def refuse(connection, reason = NOT_UNDERSTOOD)
    write(connection, {"event" => "refused", "reason" => reason})
  end

  def write(connection, event, bytes = "")
    connection.write("#{JSON.generate(event)}\n", bytes)
  end
end
