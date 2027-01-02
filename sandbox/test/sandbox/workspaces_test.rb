# frozen_string_literal: true

require "test_helper"
require "support/running_sandbox"
require "tmpdir"

describe Sandbox::Workspaces do
  let(:dir) { Dir.mktmpdir }
  let(:root) { File.join(dir, "workspaces") }
  let(:temporary) { File.join(dir, "temporary") }
  let(:evaluator) { Sandbox::Evaluator.new(temporary, env: ENV.to_h) }
  let(:workspaces) { Sandbox::Workspaces.new(Sandbox::Folders.new(root), evaluator) }
  let(:connection) { UNIXSocket.pair }

  before { FileUtils.mkdir([root, temporary]) }

  after do
    evaluator.close
    connection.each(&:close)
    FileUtils.remove_entry(dir)
  end

  def run_code(workspace, code) = workspaces.run(workspace, code, connection.first) { nil }

  def news(...) = run_code(...).values_at("new_folder", "new_values", "lost")

  describe "#run" do
    it "runs nothing for a caller who is gone" do
      connection.last.close
      started = false
      answer = workspaces.run("a", "1", connection.first) { started = true }

      assert_equal([nil, false, []], [answer, started, Dir.children(root)])
    end

    it "says so when the disk takes no workspace" do
      FileUtils.remove_entry(root.tap { workspaces })

      assert_equal("refused", run_code("a", "1").fetch("event"))
    end

    it "runs nothing without the folder that the caller needs" do
      started = false
      answer = workspaces.run("a", "1", connection.first, files: ["x"]) { started = true }

      assert_equal([{"event" => "missing", "paths" => ["x"]}, false, []], [answer, started, Dir.children(root)])
    end

    it "waits for its turn, and says when that has come" do
      events = Queue.new
      first = Thread.new { workspaces.run("a", "sleep 0.3", connection.first) { events << :first } }
      events.pop
      workspaces.run("b", "1", connection.first) { events << (first.alive? ? :early : :second) }

      assert_equal(:second, events.pop)
    end

    it "says what is new and what was lost" do
      found = [news("a", "1"), news("a", "1"), news("b", "exit!"), news("a", "1")]

      assert_equal([[true, true, false], [false, false, false], [true, true, true], [false, true, false]], found)
    end
  end

  describe "#store" do
    it "says why it stored nothing" do
      assert_equal(
        {"event" => "refused", "reason" => Sandbox::Folders::OUTSIDE},
        workspaces.store("a", "../x", "x")
      )
    end

    it "stores the file for the code, and says whether the workspace is new" do
      stored = %w[x y].map { |name| workspaces.store("a", name, name) }

      assert_equal(
        [[true, false], "\"xy\""],
        [stored.map { |answer| answer.fetch("new_folder") }, run_code("a", "File.read('x') + File.read('y')")["value"]]
      )
    end
  end

  describe "#read" do
    it "says why it has no file" do
      assert_equal(
        [{"event" => "refused", "reason" => Sandbox::Folders::NO_FILE}, ""],
        workspaces.read("a", "x")
      )
    end

    it "gives a file that the code wrote" do
      run_code("a", "File.write('x', 'é')")

      assert_equal([{"event" => "file", "size" => 2}, "é".b], workspaces.read("a", "x"))
    end
  end

  describe "#reset" do
    it "takes the values and files of one workspace" do
      %w[a b].each { |workspace| run_code(workspace, "x = 1") }
      workspaces.reset("a")

      assert_equal([[true, true, false], [false, false, false]], [news("a", "1"), news("b", "1")])
    end
  end

  describe "#keep" do
    it "takes nothing for a caller who is gone, because the list may be old" do
      run_code("a", "1")
      connection.last.close

      assert_equal([nil, ["a"]], [workspaces.keep([], connection.first), Dir.children(root)])
    end

    it "takes the values and files of all others" do
      %w[a b].each { |workspace| run_code(workspace, "x = 1") }
      workspaces.keep(["b"], connection.first)

      assert_equal([[true, true, false], [false, false, false]], [news("a", "1"), news("b", "1")])
    end
  end

  describe "#reset_all" do
    it "takes everything, also what only the process still has" do
      run_code("a", "x = 1; File.write('x', 'x'); File.write(ENV.fetch('TMPDIR') + '/x', 'x')")
      workspaces.reset_all

      assert_equal([[], [], false], [Dir.children(root), Dir.children(temporary), evaluator.values?("a")])
    end
  end

  describe "#end_values" do
    it "keeps the files" do
      run_code("a", "x = 1")
      workspaces.end_values

      assert_equal([false, true, false], news("a", "1"))
    end
  end
end
