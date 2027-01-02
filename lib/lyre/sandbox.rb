# frozen_string_literal: true

require "digest"
require "json"
require "socket"

class Lyre::Sandbox
  Ran = Data.define(:output, :value, :error, :lost, :new_folder, :new_values)
  Failed = Data.define(:reason)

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

  NO_FOLDER = Failed.new(reason: "The sandbox lost the workspace, so the code didn't run. Try again.")
  NOT_REACHED = "The sandbox can't be reached, or is busy."
  NO_OWN_FILES = "The owner's files can't be put into the workspace, so the code didn't run. %s Try again later."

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

  def self.workspace(conversation) = Digest::SHA256.hexdigest(conversation)

  def run(workspace, code, files, &)
    request = {"request" => "run", "workspace" => workspace, "code" => code}
    result = connected { |connection| ask(connection, {**request, "needs_folder" => files.any?}, &) }
    return result unless result.equal?(NO_FOLDER)

    problem = store_all(workspace, files, &)
    return Failed.new(reason: format(NO_OWN_FILES, problem)) if problem

    result = connected { |connection| ask(connection, {**request, "needs_folder" => false}, &) }
    result.is_a?(Ran) ? result.with(new_folder: true) : result
  end

  def store(workspace, path, bytes, files, &)
    answer = put(workspace, path, bytes, &)
    return answer if answer.is_a?(String)

    store_all(workspace, files, &) if answer["new_folder"]
  end

  def read(workspace, path, &)
    connected(unreachable: NOT_GIVEN, broken_off: NOT_GIVEN) do |connection|
      write(connection, {"request" => "get", "workspace" => workspace, "path" => path})
      answer, rest = read_line(connection, "", @turn_seconds, NOT_GIVEN, &)
      next if answer.nil?
      next not_given(answer) unless answer.is_a?(Hash) && answer["event"] == "file" && SIZES.include?(answer["size"])

      read_bytes(connection, rest, answer["size"], &)
    end
  end

  private

  def connected(unreachable: UNREACHABLE, broken_off: BROKEN_OFF)
    connection = connect
    return Failed.new(reason: unreachable) unless connection

    begin
      connection.timeout = @turn_seconds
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

  def store_all(workspace, files, &)
    files.each do |path, bytes|
      problem = put(workspace, path, bytes, &)
      next unless problem.is_a?(String)

      connected { |connection| write(connection, {"request" => "reset", "workspace" => workspace}) }
      return problem
    end

    nil
  end

  def put(workspace, path, bytes, &)
    request = {"request" => "put", "workspace" => workspace, "path" => path, "size" => bytes.bytesize}
    answer = connected do |connection|
      write(connection, request, bytes)
      read_line(connection, "", @turn_seconds, BUSY, &).first
    end

    return NOT_REACHED unless answer.is_a?(Hash)
    return answer if answer["event"] == "stored"

    reason = answer["reason"]
    answer["event"] == "refused" && text?(reason) ? reason : NOT_REACHED
  end

  def write(connection, request, bytes = "") = connection.write("#{JSON.generate(request)}\n", bytes)

  def ask(connection, request, &)
    write(connection, request)
    started, rest = read_line(connection, "", @turn_seconds, BUSY, &)
    return started if started.nil? || started.is_a?(Failed)
    return NO_FOLDER if started["event"] == "no_folder"
    return refusal(started) unless started["event"] == "started"

    finished, = read_line(connection, rest, @run_seconds, SILENT, &)
    finished.is_a?(Hash) ? ran(finished) : finished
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

    Ran.new(output:, value:, error:, lost:, new_folder:, new_values:)
  end

  def text?(value) = value.is_a?(String) && value.length <= LONGEST_TEXT

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
