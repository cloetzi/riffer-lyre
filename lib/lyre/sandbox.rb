# frozen_string_literal: true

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

  def run(workspace, code, &)
    connection = connect
    return Failed.new(reason: UNREACHABLE) unless connection

    begin
      ask(connection, workspace, code, &)
    ensure
      connection.close
    end
  end

  private

  def connect
    Socket.tcp(@host, @port, connect_timeout: CONNECT_SECONDS, resolv_timeout: CONNECT_SECONDS)
  rescue SystemCallError, SocketError
    nil
  end

  def ask(connection, workspace, code, &)
    connection.puts(JSON.generate({"request" => "run", "workspace" => workspace, "code" => code}))
    started, rest = read_line(connection, "", @turn_seconds, BUSY, &)
    return started if started.nil? || started.is_a?(Failed)
    return refusal(started) unless started["event"] == "started"

    finished, = read_line(connection, rest, @run_seconds, SILENT, &)
    finished.is_a?(Hash) ? ran(finished) : finished
  rescue SystemCallError, EOFError
    Failed.new(reason: BROKEN_OFF)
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
