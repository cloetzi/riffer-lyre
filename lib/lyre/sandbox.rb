# frozen_string_literal: true

require "json"
require "socket"

class Lyre::Sandbox
  class NotReset < StandardError
  end

  Ran = Data.define(:output, :value, :error, :lost, :new_folder, :new_values, :not_taken)
  Failed = Data.define(:reason)
  Missing = Data.define(:paths)
  Added = Data.define(:new_folder, :not_taken)

  ADDRESS = %r{\A(?<host>[^\s:/\[\]]+|\[[\h:.]+\]):(?<port>\d{1,5})\z}
  PORTS = 1..65_535
  CONNECT_SECONDS = 3
  TURN_SECONDS = 60
  RUN_SECONDS = 45
  CHECK_SECONDS = 0.1
  CHUNK = 64 * 1024
  LONGEST_ANSWER = 400_000
  LONGEST_TEXT = 17_000

  UNREACHABLE = "The sandbox can't be reached, so the code didn't run. Try again later."
  BUSY = "The sandbox is busy with the code of another conversation, so the code didn't run. Try again later."
  SILENT = "The sandbox didn't answer in time. The code may have run in part."
  BROKEN_OFF = "The connection to the sandbox broke off. The code may have run in part."
  NOT_UNDERSTOOD = "The sandbox gave an answer that Lyre doesn't understand. The code may have run."

  NOT_GIVEN = "The sandbox didn't give the file, because it can't be reached, or is busy. Try again later."
  SIZES = 0..Lyre::Attachments::MAX_BYTES

  def self.address?(text)
    match = ADDRESS.match(text)
    !match.nil? && PORTS.cover?(match[:port].to_i)
  end

  def initialize(address, turn_seconds: TURN_SECONDS, run_seconds: RUN_SECONDS)
    host, _, port = address.rpartition(":")
    @host = host.delete("[]")
    @port = port.to_i
    @turn_seconds = turn_seconds
    @run_seconds = run_seconds
  end

  def run(workspace, code, files = nil, &)
    request = {"request" => "run", "workspace" => workspace, "code" => code}
    paths = files&.paths || []
    result = start({**request, "files" => paths}, &)
    return result unless result.is_a?(Missing)
    return Failed.new(reason: NOT_UNDERSTOOD) unless files

    added = add(workspace, files, paths & result.paths, &)
    return added unless added.is_a?(Added)

    result = start({**request, "files" => []}, &)
    case result
    when Ran
      result.with(new_folder: added.new_folder || result.new_folder, not_taken: added.not_taken)
    when Missing
      Failed.new(reason: NOT_UNDERSTOOD)
    else
      result
    end
  end

  def reset?(workspace, &) = done?({"request" => "reset", "workspace" => workspace}, &)

  def keep?(workspaces, &) = done?({"request" => "keep", "workspaces" => workspaces}, &)

  def reset_all?(&) = done?({"request" => "reset_all"}, &)

  def read(workspace, path, &)
    request = {"request" => "get", "workspace" => workspace, "path" => path}
    connected(request, unreachable: NOT_GIVEN, broken_off: NOT_GIVEN) do |connection|
      answer, rest = read_line(connection, "", @turn_seconds, NOT_GIVEN, &)
      next if answer.nil?
      next not_given(answer) unless answer.is_a?(Hash) && answer["event"] == "file" && SIZES.include?(answer["size"])

      read_bytes(connection, rest, answer["size"], &)
    end
  end

  private

  def done?(request, &)
    answer = ask(request, &)
    answer.is_a?(Hash) && answer["event"] == "reset"
  end

  def add(workspace, files, paths, &)
    new_folder = false
    # @type var not_taken: Array[String]
    not_taken = []
    paths.each do |path|
      bytes = files.read(path)
      next not_taken << path unless bytes

      request = {"request" => "put", "workspace" => workspace, "path" => path, "size" => bytes.bytesize}
      answer = ask(request, bytes, &)
      return answer unless answer.is_a?(Hash)

      new_folder ||= answer["new_folder"] == true
      not_taken << path unless answer["event"] == "stored"
    end

    Added.new(new_folder:, not_taken:)
  end

  def start(request, &)
    connected(request) do |connection|
      started, rest = read_line(connection, "", @turn_seconds, BUSY, &)
      next started if started.nil? || started.is_a?(Failed)
      next missing(started) if started["event"] == "missing"
      next refusal(started) unless started["event"] == "started"

      finished, = read_line(connection, rest, @run_seconds, SILENT, &)
      finished.is_a?(Hash) ? ran(finished) : finished
    end
  end

  def ask(request, bytes = "", &)
    connected(request, bytes) { |connection| read_line(connection, "", @turn_seconds, BUSY, &).first }
  end

  def connected(request, bytes = "", unreachable: UNREACHABLE, broken_off: BROKEN_OFF)
    connection = connect
    return Failed.new(reason: unreachable) unless connection

    begin
      connection.timeout = @turn_seconds
      connection.write("#{JSON.generate(request)}\n", bytes)
      yield(connection)
    rescue SystemCallError, IOError
      Failed.new(reason: broken_off)
    ensure
      connection.close
    end
  end

  def connect
    Socket.tcp(@host, @port, connect_timeout: CONNECT_SECONDS, resolv_timeout: CONNECT_SECONDS)
  rescue SystemCallError, SocketError
    nil
  end

  def read_line(connection, read, seconds, too_late)
    limit = clock + seconds
    until read.include?("\n")
      return [nil, ""] if yield
      return [Failed.new(reason: too_late), ""] if clock > limit
      return [Failed.new(reason: NOT_UNDERSTOOD), ""] if read.bytesize > LONGEST_ANSWER
      next unless connection.wait_readable(CHECK_SECONDS)

      read += connection.readpartial(CHUNK)
    end

    line, _, rest = read.partition("\n")
    [parse(line), rest]
  end

  def read_bytes(connection, read, size)
    limit = clock + @run_seconds
    while read.bytesize < size
      return if yield
      return Failed.new(reason: NOT_GIVEN) if clock > limit

      read += connection.readpartial(CHUNK) if connection.wait_readable(CHECK_SECONDS)
    end

    read.byteslice(0, size)
  end

  def not_given(answer)
    reason = answer["reason"] if answer.is_a?(Hash) && answer["event"] == "refused"
    Failed.new(reason: text?(reason) ? reason : NOT_GIVEN)
  end

  def parse(line)
    answer = JSON.parse(line.dup.force_encoding(Encoding::UTF_8).scrub)
    answer.is_a?(Hash) ? answer : Failed.new(reason: NOT_UNDERSTOOD)
  rescue JSON::ParserError
    Failed.new(reason: NOT_UNDERSTOOD)
  end

  def missing(answer)
    paths = answer["paths"]
    paths.is_a?(Array) ? Missing.new(paths:) : Failed.new(reason: NOT_UNDERSTOOD)
  end

  def refusal(answer)
    reason = answer["reason"]
    return Failed.new(reason: NOT_UNDERSTOOD) unless answer["event"] == "refused" && text?(reason)

    Failed.new(reason: "The sandbox refused to run the code: #{reason}")
  end

  def ran(answer)
    output, value, error = answer.values_at("output", "value", "error")
    lost, new_folder, new_values = answer.values_at("lost", "new_folder", "new_values")
    known = answer["event"] == "finished" &&
      text?(output) &&
      [value, error].compact.all? { |text| text?(text) } &&
      [lost, new_folder, new_values].all? { |flag| [true, false].include?(flag) }
    return Failed.new(reason: NOT_UNDERSTOOD) unless known

    Ran.new(output:, value:, error:, lost:, new_folder:, new_values:, not_taken: [])
  end

  def text?(value) = value.is_a?(String) && value.length <= LONGEST_TEXT

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
