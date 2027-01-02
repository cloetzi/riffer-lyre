# frozen_string_literal: true

require "test_helper"
require "sandbox"
require "socket"
require "tmpdir"

describe Sandbox::Evaluator do
  let(:dir) { File.realpath(Dir.mktmpdir) }
  let(:temporary) { File.join(dir, "temporary").tap { |path| Dir.mkdir(path) } }
  let(:run_seconds) { 20 }
  let(:memory) { nil }
  let(:evaluator) do
    Sandbox::Evaluator.new(temporary, env: ENV.to_h.merge("SECRET" => "x"), memory:, run_seconds:)
  end

  let(:connection) { UNIXSocket.pair }

  after do
    evaluator.close
    connection.each(&:close)
    FileUtils.remove_entry(dir)
  end

  def run_code(code, workspace: "a") = evaluator.run(workspace, dir, code, connection.first)

  def value(code, **) = run_code(code, **).fetch("value")

  describe "#values?" do
    it "is for a workspace that has run code in the process that still runs" do
      before = evaluator.values?("a")
      run_code("1")
      after = %w[a b].map { |workspace| evaluator.values?(workspace) }
      run_code("exit!")

      assert_equal([false, [true, false], false], [before, after, evaluator.values?("a")])
    end
  end

  describe "#run" do
    it "gives the output and the value" do
      assert_equal(
        {"output" => "hi\nchild\n", "value" => "[1]", "error" => nil, "lost" => false},
        run_code("puts 'hi'; system('echo child'); [1]")
      )
    end

    it "gives the code only the variables that Ruby needs" do
      names = Sandbox::Evaluator::ENVIRONMENT + %w[RUBY_BOX HOME TMPDIR]

      assert_equal("[]", value("ENV.keys - #{names.inspect}"))
    end

    it "gives no output of what an earlier run left behind" do
      run_code("fork { trap('TERM', 'IGNORE'); sleep 0.3; puts 'late' }; sleep 0.1")
      sleep(0.5)

      assert_equal("on time\n", run_code("puts 'on time'").fetch("output"))
    end

    it "reads no more than a share of an output that never ends" do
      run_code("fork { Process.setsid; loop { puts 'x' * 1000 } }.then { |pid| File.write('pid', pid) }")
      result = value("1")
      Process.kill("KILL", Integer(File.read(File.join(dir, "pid"))))

      assert_equal("1", result)
    end

    it "says that the process ended, with what was printed, and starts a new one" do
      result = run_code("x = 1; puts 'bye'; fork { sleep }; exit!")

      assert_equal(
        [{"output" => "bye\n", "value" => nil, "error" => Sandbox::Evaluator::ENDED, "lost" => true}, "nil"],
        [result, value("defined?(x)")]
      )
    end

    it "starts a new process when the old one is gone" do
      run_code("x = 1; $0 = 'x'; File.write('pid', Process.pid)")
      Process.kill("KILL", Integer(File.read(File.join(dir, "pid"))))
      sleep(0.01) while evaluator.values?("a")

      assert_equal({"output" => "", "value" => "nil", "error" => nil, "lost" => false}, run_code("defined?(x)"))
    end

    it "takes no endless report" do
      result = run_code("IO.for_fd(4, autoclose: false).then { |io| loop { io.write('x' * 10_000) } }")

      assert_equal([Sandbox::Evaluator::ENDED, true], result.values_at("error", "lost"))
    end

    it "ends the process when the code stops listening, also to its end" do
      connection.last.close
      result = run_code("begin; sleep; ensure; loop {}; end")

      assert_equal(["Stopped.", true], result.values_at("error", "lost"))
    end

    describe "with little time" do
      let(:run_seconds) { 0.5 }

      it "stops the code and keeps the values" do
        value("x = 1")
        result = run_code("loop { puts 'x' }")

        assert_equal(
          ["Stopped after 0.5 seconds.", false, "1"],
          [*result.values_at("error", "lost"), value("x")]
        )
      end
    end

    describe "with little memory" do
      let(:memory) { Sandbox::Evaluator::MEMORY }

      it "ends the process when the code uses more" do
        skip("needs Linux") unless RUBY_PLATFORM.include?("linux")
        result = run_code("x = []; loop { x << ('x' * 10_000_000) }")

        assert_equal([true, "1"], [result.fetch("lost"), value("1")])
      end
    end
  end

  describe "#drop" do
    it "does nothing for a workspace without values" do
      value("x = 1")
      evaluator.drop("b")

      assert_equal("1", value("x"))
    end

    it "ends the process when no other workspace has values" do
      process = value("Process.pid")
      evaluator.drop("a")

      refute_equal(process, value("Process.pid"))
    end

    it "keeps the values of the others" do
      value("x = 1")
      value("x = 2", workspace: "b")
      evaluator.drop("a")

      assert_equal(%w[nil 2], [value("defined?(x)"), value("x", workspace: "b")])
    end
  end

  describe "#keep" do
    it "drops the values of all others" do
      value("1")
      evaluator.keep(["a"])
      kept = evaluator.values?("a")
      evaluator.keep(["b"])

      assert_equal([true, false], [kept, evaluator.values?("a")])
    end
  end

  describe "#close" do
    it "ends the process and can be called again" do
      value("1")
      2.times { evaluator.close }

      refute(evaluator.values?("a"))
    end
  end

  describe "#clear" do
    it "ends the process and empties the folder for temporary files" do
      value("require 'tmpdir'; File.write(File.join(Dir.tmpdir, 'x'), 'x')")
      evaluator.clear

      assert_equal([false, []], [evaluator.values?("a"), Dir.children(temporary)])
    end
  end
end
