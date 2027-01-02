# frozen_string_literal: true

require "json"
require "rbconfig"

class Sandbox::Evaluator
  PROGRAM = File.expand_path("../../inner.rb", __dir__)
  ENVIRONMENT = %w[PATH LANG GEM_HOME GEM_PATH].freeze
  MEMORY = 1024 * 1024 * 1024
  RUN_SECONDS = 30
  STOP_SECONDS = 1
  CHUNK = 64 * 1024
  MOST_LEFT_OUTPUT = 1024 * 1024
  LARGEST_REPORT = 1024 * 1024
  ENDED = "The Ruby process ended: the code left it, crashed it, or used too much memory or too many processes."

  def initialize(temporary, env:, memory: nil, processes: nil, run_seconds: RUN_SECONDS)
    @temporary = temporary
    @env = env.slice(*ENVIRONMENT).merge("RUBY_BOX" => "1", "HOME" => temporary, "TMPDIR" => temporary)
    @limits = {rlimit_as: memory, rlimit_nproc: processes}.compact
    @run_seconds = run_seconds
    @workspaces = []
  end

  def values?(workspace) = running? && @workspaces.include?(workspace)

  def run(workspace, folder, code, connection)
    start unless running?
    read_output(Sandbox::CutText.new)
    @workspaces |= [workspace]
    command("command" => "run", "workspace" => workspace, "folder" => folder, "code" => code)
    output = Sandbox::CutText.new
    report = wait_for_report(connection, output)
    read_output(output)
    finish(output, report)
  end

  def drop(workspace)
    return unless values?(workspace)

    @workspaces -= [workspace]
    return close if @workspaces.empty?

    command("command" => "drop", "workspace" => workspace)
  end

  def keep(workspaces)
    (@workspaces - workspaces).each { |workspace| drop(workspace) }
  end

  def close
    if (process = @process)
      kill
      process.join
      [@commands, @reports, @output].each(&:close)
    end

    @process = nil
    @workspaces = []
  end

  def clear
    close
    Dir.each_child(@temporary) { |name| Sandbox::Folders.delete(File.join(@temporary, name)) }
  end

  private

  def running? = @process&.alive? || false

  def start
    clear
    commands, @commands = IO.pipe
    @reports, reports = IO.pipe
    @output, output = IO.pipe(binmode: true)
    @pid = spawn(
      @env,
      RbConfig.ruby,
      "-W:no-experimental",
      "-EUTF-8",
      PROGRAM,
      spawn_options(commands, reports, output)
    )
    [commands, reports, output].each(&:close)
    @process = Thread.new do
      Process.wait(@pid)
      kill
    end
  end

  def spawn_options(commands, reports, output)
    # @type var options: Hash[Symbol | Integer | Array[Symbol], String | Integer | bool | IO]
    options = {:in => File::NULL, %i[out err] => output, 3 => commands, 4 => reports}
    options.merge(pgroup: true, unsetenv_others: true, **@limits)
  end

  def kill
    Process.kill("KILL", -@pid)
  rescue Errno::ESRCH
    nil
  end

  def command(fields)
    @commands.puts(JSON.generate(fields))
  rescue Errno::EPIPE
    nil
  end

  def wait_for_report(connection, output)
    limit = clock + @run_seconds
    written = +""
    # @type var stopped: String?
    stopped = nil
    until written.end_with?("\n")
      watched = [@reports, @output, connection].take(stopped ? 2 : 3)
      readable = readable(watched, [limit - clock, 0].max)
      if clock >= limit || readable.include?(connection)
        return {"error" => stopped, "broken" => true} if stopped

        stopped = clock >= limit ? "Stopped after #{@run_seconds} seconds." : "Stopped."
        command("command" => "stop")
        limit = clock + STOP_SECONDS
      end

      read_output(output) if readable.include?(@output)
      next unless readable.include?(@reports)

      part = @reports.read_nonblock(CHUNK, exception: false)
      unless part.is_a?(String) && written.bytesize < LARGEST_REPORT
        return {
          "error" => stopped || ENDED,
          "broken" => true
        }
      end

      written << part
    end

    report = JSON.parse(written)
    stopped ? report.merge("value" => nil, "error" => stopped) : report
  end

  def readable(ios, seconds)
    ready, = IO.select(ios, nil, nil, seconds)
    ready || []
  end

  def read_output(output)
    size = 0
    while size < MOST_LEFT_OUTPUT
      bytes = @output.read_nonblock(CHUNK, exception: false)
      return unless bytes.is_a?(String)

      output << bytes
      size += bytes.bytesize
    end
  end

  def finish(output, report)
    lost = report.fetch("broken", false)
    close if lost
    {"output" => output.to_s, "value" => report["value"], "error" => report["error"], "lost" => lost}
  end

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
