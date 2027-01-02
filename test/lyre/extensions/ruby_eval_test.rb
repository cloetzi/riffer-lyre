# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/offered_episode"
require "support/running_sandbox"

describe Lyre::Extensions::RubyEval do
  let(:sandbox) { RunningSandbox.new }
  let(:cancel_flag) { Riffer::Rig::Runtime::CancelFlag.new }
  let(:context) { Riffer::Agent::Context.new({cancel_flag:}) }
  let(:tool) { tool_of("room") }

  after { sandbox.close }

  def tool_of(workspace)
    client = Lyre::Sandbox.new("127.0.0.1:#{sandbox.port}")
    run_ruby = -> (code, stopped) { client.run(workspace, code, &stopped) }
    Lyre::Extensions::RubyEval.call(run_ruby).trial({}).tools.fetch("ruby_eval")
  end

  def run_code(code, tool: self.tool()) = tool.new.call_with_validation(context:, code:)

  def answer(...) = run_code(...).then { |response| [response.error?, response.content] }

  describe ".load" do
    it "has no tool where nobody can run Ruby" do
      folder = LearnedFolder.new
      loaded, problems = Lyre::Extensions::RubyEval.load(nil, {})
      built = [nil, OfferedEpisode.build(folder), OfferedEpisode.build(folder, run_ruby: -> { })].map do |episode|
        loaded.build(nil, episode).nil?
      end

      assert_equal([[true, true, false], []], [built, problems])
    ensure
      folder.remove
    end
  end

  describe "the tool" do
    it "refuses a context from the model, which would replace the one that stops it" do
      call = Riffer::Messages::Assistant::ToolCall.new(
        call_id: "1",
        name: "ruby_eval",
        arguments: JSON.generate(code: "1", context: "x")
      )
      _call, response = Riffer::Tools::Runtime::Inline.new.execute([call], tools: [tool], context:).first

      assert_equal(
        [Lyre::Mcp::Tool::CONTEXT_REFUSAL, []],
        [response.content, Dir.children(sandbox.workspaces)]
      )
    end

    it "runs nothing in a turn that was stopped" do
      cancel_flag.set

      assert_equal([:cancelled, []], [run_code("1").error_type, Dir.children(sandbox.workspaces)])
    end

    it "ends when the turn is stopped" do
      run_code("1")
      stopping = Thread.new { sleep(0.2).then { cancel_flag.set } }

      assert_equal(:cancelled, run_code("sleep").error_type)
    ensure
      stopping.join
    end

    it "says why the code didn't run" do
      sandbox.stop_listening

      assert_equal([true, Lyre::Sandbox::UNREACHABLE], answer("1"))
    end

    it "gives what the code printed and its value, and keeps its variables" do
      assert_equal(
        [[false, "#{Lyre::Extensions::RubyEval::NO_FILES}\nhi\n=> 1"], [false, "[It printed nothing.]\n=> 2"]],
        [answer("puts 'hi'; x = 1"), answer("x + 1")]
      )
    end

    it "gives the error of the code" do
      run_code("1")

      assert_equal(
        [true, "a\nno (RuntimeError)\n  from ruby_eval:1:in '<compiled>'"],
        answer("puts 'a'; raise 'no'")
      )
    end

    it "names the files of the owner that the sandbox doesn't have" do
      ran = Lyre::Sandbox::Ran.new(
        output: "",
        value: "1",
        error: nil,
        lost: false,
        new_folder: false,
        new_values: false,
        not_taken: %w[received/a received/b]
      )
      tool = Lyre::Extensions::RubyEval.call(-> (_code, _stopped) { ran }).trial({}).tools.fetch("ruby_eval")

      assert_equal(
        "[The sandbox doesn't have these files of the owner: received/a, received/b.]\n[It printed nothing.]\n=> 1",
        run_code("1", tool:).content
      )
    end

    it "says when the variables are lost" do
      run_code("1")

      assert_equal(
        [true, "[It printed nothing.]\n#{Sandbox::Evaluator::ENDED}\n#{Lyre::Extensions::RubyEval::LOST}"],
        answer("exit!")
      )
    end

    it "says when another conversation lost the variables" do
      run_code("x = 1")
      run_code("exit!", tool: tool_of("other"))

      assert_equal(
        [false, "#{Lyre::Extensions::RubyEval::NO_VALUES}\n[It printed nothing.]\n=> nil"],
        answer("defined?(x)")
      )
    end
  end
end
