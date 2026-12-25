# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/scripted_provider"

describe Lyre::CLI::Answer do
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  after { ScriptedProvider.unregister }

  def answer(*responses, extensions: [])
    ScriptedProvider.answer_with(*responses)
    runtime = Riffer::Rig::Runtime.new("scripted/model", extensions:)
    status = Lyre::CLI::Answer.call(runtime, "Hello?", out:, err:)
    [status, out.string, err.string]
  end

  def extension(&) = Riffer::Rig.extension("test", &)

  def interrupting_tool
    tool = Class.new(Riffer::Tool)
    tool.identifier("interrupt")
    tool.description("Presses Ctrl-C")
    tool.define_method(:call) do |context:|
      Process.kill("INT", Process.pid)
      sleep(0.01) until context[:cancel_flag].set?
      Riffer::Tools::Response.text("interrupted")
    end

    tool
  end

  describe ".call" do
    it "ends the line when the model fails in the middle of it" do
      ScriptedProvider.fail_after("It is", Riffer::Error.new("overloaded"))
      runtime = Riffer::Rig::Runtime.new("scripted/model")
      begin
        Lyre::CLI::Answer.call(runtime, "Hello?", out:, err:)
      rescue Riffer::Error
        nil
      end

      assert_equal("It is\n", out.string)
    end

    it "prints the answer and returns 0" do
      assert_equal([0, "It is noon. \n", ""], answer({content: "It is noon."}))
    end

    it "starts a new line for the text after a tool call" do
      assert_equal(
        [0, "Let me look. \nIt is noon. \n", ""],
        answer({content: "Let me look.", tool_calls: [{name: "clock", arguments: {}}]}, {content: "It is noon."})
      )
    end

    it "prints a notice to the error output" do
      noisy = extension { |rig| rig.on(:turn_end) { raise "no disk" } }

      assert_equal([0, "Noon. \n", "turn_end hook failed: no disk\n"], answer({content: "Noon."}, extensions: [noisy]))
    end

    it "returns 130 when Ctrl-C cancels the turn" do
      tools = extension { |rig| rig.tool(interrupting_tool) }
      call = {content: "One moment.", tool_calls: [{name: "interrupt", arguments: {}}]}

      assert_equal([130, "One moment. \n", ""], answer(call, {content: "Too late."}, extensions: [tools]))
    end

    it "puts back the previous Ctrl-C handler" do
      handler = -> (_signal) { }
      original = Signal.trap("INT", handler)
      answer({content: "Noon."})

      assert_same(handler, Signal.trap("INT", original))
    end

    it "prints the reason and returns 1 when the answer stops early" do
      assert_equal(
        [1, "It is. \n", "the answer is not complete: length\n"],
        answer({content: "It is", finish_reason: :length})
      )
    end
  end
end
