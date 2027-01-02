# frozen_string_literal: true

require "test_helper"
require "sandbox"
require "json"
require "rbconfig"
require "tmpdir"

describe Sandbox::Boxes do
  let(:dir) { File.realpath(Dir.mktmpdir) }

  before { start }

  after do
    Process.kill("KILL", -@process)
    Process.wait(@process)
    [@commands, @reports, @output].each(&:close)
    FileUtils.remove_entry(dir)
  end

  def start
    commands, @commands = IO.pipe
    @reports, reports = IO.pipe
    @output, output = IO.pipe
    files = {3 => commands, 4 => reports, %i[out err] => output}
    options = {unsetenv_others: true, pgroup: true, **files}
    env = {"RUBY_BOX" => "1", "TMPDIR" => dir, "PATH" => ENV.fetch("PATH")}
    @process = spawn(env, RbConfig.ruby, "-W:no-experimental", Sandbox::Evaluator::PROGRAM, options)
    [commands, reports, output].each(&:close)
  end

  def tell(**fields) = @commands.puts(JSON.generate(fields))

  def run_code(code, workspace: "a")
    tell(command: "run", workspace:, folder: dir, code:)
    JSON.parse(@reports.gets)
  end

  def printed = @output.read_nonblock(10_000)

  def values(*codes, **) = codes.map { |code| run_code(code, **).then { |report| report["value"] || report } }

  describe "#serve" do
    it "ends with its commands" do
      @commands.close

      assert_nil(@reports.gets)
    end

    it "keeps variables, methods and constants from run to run" do
      assert_equal([":f", "6"], values("x = 1; Y = 2; def f = 3", "x + Y + f"))
    end

    it "keeps workspaces apart" do
      values("x = 1; class String; def shout = upcase; end; Y = 2")

      assert_equal(["[nil, nil, false]"], values("[defined?(x), defined?(Y), 'a'.respond_to?(:shout)]", workspace: "b"))
    end

    it "forgets a workspace" do
      values("x = 1")
      tell(command: "drop", workspace: "a")

      assert_equal(["nil"], values("defined?(x)"))
    end

    it "works in the folder of the workspace" do
      assert_equal([dir.inspect], values("Dir.chdir('/'); Dir.chdir('#{dir}'); Dir.pwd"))
    end

    it "gives an error with the lines of the code only" do
      report = run_code("def f = Integer('x')\n\nf")

      assert_equal(
        {
          "error" => "invalid value for Integer(): \"x\" (ArgumentError)\n" \
            "  from ruby_eval:1:in 'Kernel#Integer'\n  from ruby_eval:1:in 'Object#f'\n" \
            "  from ruby_eval:3:in '<compiled>'"
        },
        report
      )
    end

    it "gives an error for code that isn't Ruby" do
      assert_match(/\Aruby_eval:1: syntax error/, run_code("1 +").fetch("error"))
    end

    it "gives an error whose message can't be read" do
      report = run_code("class Bad < StandardError; def message = raise('no'); end; raise Bad")

      assert_equal({"error" => "An error whose message raises an error itself (RuntimeError)."}, report)
    end

    it "goes on after the code ends itself" do
      reports = [run_code("exit"), run_code("Thread.exit")]

      assert_equal(
        [["exit (SystemExit)", "The code ended its own thread."], ["1"]],
        [reports.map { |report| report.fetch("error").lines.first.chomp }, values("1")]
      )
    end

    it "says that the memory was used up" do
      assert_equal(
        {"error" => "The code used too much memory.", "broken" => true},
        run_code("raise NoMemoryError")
      )
    end

    it "puts the output back that the code closed or replaced" do
      values("require 'stringio'; $stdout = StringIO.new; puts 'lost'", "STDOUT.close", "IO.for_fd(1).close")
      values("puts 'seen'; warn 'too'; system('echo child')", workspace: "b")

      assert_equal("seen\ntoo\nchild\n", printed)
    end

    it "stops the code when it is told to" do
      tell(command: "run", workspace: "a", folder: dir, code: "x = 1; puts 'on'; loop {}")
      @output.gets
      tell(command: "stop")

      assert_equal([{"error" => "The code ended its own thread."}, ["1"]], [JSON.parse(@reports.gets), values("x")])
    end

    it "ends the threads and processes that the code leaves behind" do
      values("$thread = Thread.new { sleep }; $processes = [spawn('sleep 60'), fork { sleep }]")
      alive = "begin; Process.wait(pid, Process::WNOHANG).nil?; rescue SystemCallError; false; end"

      assert_equal(
        ["false", "[false, false]"],
        values("$thread.alive?", "sleep 0.3; $processes.map { |pid| #{alive} }")
      )
    end

    it "says that a thread can't be ended" do
      report = run_code("Thread.new { begin; sleep; ensure; loop {}; end }; sleep 0.1; 1")

      assert_equal({"value" => "1", "broken" => true}, report)
    end
  end
end
