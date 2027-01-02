# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/fake_sandbox"
require "support/running_sandbox"

describe Lyre::Workspaces do
  let(:folder) { ConversationFolder.new }
  let(:sandbox) { FakeSandbox.new }
  let(:live) { ["a"] }
  let(:workspaces) { workspaces_in(sandbox) }

  after { folder.remove }

  def workspaces_in(sandbox) = Lyre::Workspaces.new(sandbox, folder.eraser) { live }

  def run_code(workspace, code = "1", workspaces: self.workspaces()) = workspaces.run(workspace, code) { false }

  def tidy = workspaces.due(folder.now).each(&:run)

  def erase = folder.eraser.erase(folder.eraser.find(["my sister Ann"]))

  def calls = sandbox.calls.map(&:first)

  describe "#run" do
    it "runs nothing beside what the owner had deleted while the sandbox was down" do
      erase
      sandbox.down = true
      failed = run_code("a")
      sandbox.down = false
      ran = run_code("a")

      assert_equal(
        [Lyre::Sandbox::UNREACHABLE, :ran, %i[reset_all reset_all run]],
        [failed.reason, ran, calls]
      )
    end
  end

  describe "#read" do
    def read = workspaces.read("a", "out.csv") { false }

    it "gives nothing that the owner had deleted while the sandbox was down" do
      erase
      sandbox.down = true
      failed = read
      sandbox.down = false
      bytes = read

      assert_equal(
        [Lyre::Sandbox::NOT_GIVEN, "bytes", [[:reset_all], [:reset_all], [:read, "a", "out.csv"]]],
        [failed.reason, bytes, sandbox.calls]
      )
    end
  end

  describe "#run_beside_chats" do
    it "has a workspace of its own, which is reset afterwards" do
      tidy
      runs = Array.new(2) { workspaces.run_beside_chats }
      runs.each { |run| run.call("1", -> { false }) }
      used = sandbox.calls.drop(1).map { |call| call.fetch(1) }
      tidy

      assert_equal([2, used], [used.uniq.size, sandbox.calls.last(2).map(&:last)])
    end
  end

  describe "#reset_all?" do
    it "leaves it for later while the sandbox is down" do
      erase
      sandbox.down = true

      assert_equal([false, true], [workspaces.reset_all? { false }, folder.eraser.workspaces_left?])
    end

    it "takes a word that only a variable of another conversation has" do
      running = RunningSandbox.new
      real = workspaces_in(Lyre::Sandbox.new("127.0.0.1:#{running.port}"))
      %w[a b].each { |name| run_code(name, "word = 'Ann'", workspaces: real) }
      erase
      done = real.reset_all? { false }

      assert_equal(
        [true, false, "nil", "nil"],
        [
          done,
          folder.eraser.workspaces_left?,
          *%w[a b].map { |name| run_code(name, "defined?(word)", workspaces: real).value }
        ]
      )
    ensure
      running.close
    end
  end

  describe "#due" do
    it "keeps only the live ones at the start" do
      tidy
      tidy

      assert_equal([[:keep, ["a"]]], sandbox.calls)
    end

    it "resets what was used and is no longer live" do
      tidy
      %w[a b].each { |workspace| run_code(workspace) }
      live.clear
      2.times { tidy }

      assert_equal([[:reset, "a"], [:reset, "b"]], sandbox.calls.drop(3))
    end

    it "does the rest of what the owner had deleted" do
      tidy
      erase
      2.times { tidy }

      assert_equal(%i[keep reset_all], calls)
    end

    it "has nothing at a time of its own" do
      assert_nil(workspaces.next_at)
    end
  end

  describe "#tidy" do
    def failed
      tidy
      nil
    rescue Lyre::Sandbox::NotReset => e
      e.class
    end

    it "fails while the sandbox is down, at the start and later, and is due again" do
      found = [true, false, true].map do |down|
        sandbox.down = down
        error = failed
        run_code("b")
        error
      end

      assert_equal(
        [[Lyre::Sandbox::NotReset, nil, Lyre::Sandbox::NotReset], 1],
        [found, workspaces.due(folder.now).size]
      )
    end
  end
end
