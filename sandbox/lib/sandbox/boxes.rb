# frozen_string_literal: true

require "json"

class Sandbox::Boxes
  CODE = "ruby_eval"
  CHECK_SECONDS = 0.05
  END_SECONDS = 1

  def initialize(commands, reports)
    @commands = commands
    @reports = reports
    [commands, reports].each { |io| io.close_on_exec = true }
    @stdout = $stdout.dup
    @stderr = $stderr.dup
    @process = Process.pid
    @bindings = {}
  end

  def serve
    restore_outputs
    while (line = @commands.gets)
      command = JSON.parse(line)
      case command.fetch("command")
      when "run"
        report = run(command.fetch("workspace"), command.fetch("folder"), command.fetch("code"))
        @reports.puts(JSON.generate(report))
        @reports.flush
      when "drop"
        @bindings.delete(command.fetch("workspace"))
      end
    end
  end

  private

  def run(workspace, folder, code)
    runner = Thread.new { evaluate(workspace, folder, code) }
    until runner.join(CHECK_SECONDS)
      runner.kill if @commands.wait_readable(0)
    end

    report = runner.value || {"error" => "The code ended its own thread."}
    end_children
    end_threads
    restore_outputs
    other_threads.empty? ? report : report.merge("broken" => true)
  end

  def evaluate(workspace, folder, code)
    Dir.chdir(folder)
    binding = @bindings[workspace] ||= Ruby::Box.new.eval("binding")
    {"value" => Sandbox::CutText.of(binding.eval(code, CODE, 1).inspect)}
  rescue NoMemoryError
    {"error" => "The code used too much memory.", "broken" => true}
  rescue Exception => e
    {"error" => Sandbox::CutText.of(describe(e, folder))}
  end

  def describe(error, folder)
    inside = Array(error.backtrace).select { |line| line.start_with?("#{CODE}:", folder) }
    [error.detailed_message(highlight: false), *inside.map { |line| "  from #{line}" }].join("\n")
  rescue StandardError => e
    "An error whose message raises an error itself (#{e.class})."
  end

  def end_children
    trap("TERM") { exit!(1) unless Process.pid == @process }
    Process.kill("TERM", 0)
    nil while Process.wait(-1, Process::WNOHANG)
  rescue Errno::ECHILD
    nil
  end

  def end_threads
    other_threads.each do |thread|
      thread.report_on_exception = false
      thread.kill
    end

    limit = clock + END_SECONDS
    sleep(0.01) while other_threads.any? && clock < limit
  end

  def other_threads = Thread.list - [Thread.current]

  def restore_outputs
    $stdout = restored(1, @stdout)
    $stderr = restored(2, @stderr)
  end

  def restored(number, kept)
    output = IO.for_fd(number, "w", autoclose: false)
    output.reopen(kept)
    output.sync = true
    output
  end

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
