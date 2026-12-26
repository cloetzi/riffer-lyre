# frozen_string_literal: true

require "test_helper"
require "support/recorded_output"
require "support/scripted_provider"

describe Lyre::Turn do
  let(:output) { RecordedOutput.new }

  after { ScriptedProvider.unregister }

  def turn(extensions: [])
    Lyre::Turn.call(Riffer::Rig::Runtime.new("scripted/model", extensions:), "Hello?", output)
  end

  describe ".call" do
    it "ends the text when the model fails in the middle of it" do
      ScriptedProvider.fail_after("It is", Riffer::Error.new("overloaded"))
      begin
        turn
      rescue Riffer::Error
        nil
      end

      assert_equal([[:text, "It is"]], output.rest)
    end

    it "ends each text that the model writes" do
      ScriptedProvider.answer_with(
        {content: "Let me look.", tool_calls: [{name: "clock", arguments: {}}]},
        {content: "It is noon."}
      )
      turn

      assert_equal([[:text, "Let me look."], [:answer, "It is noon."]], output.rest)
    end

    it "ends each of two texts that follow each other" do
      provider = Riffer::Providers::Mock.new
      provider.define_singleton_method(:execute_stream) do |_params, events, **_|
        %w[One. Two.].each do |text|
          events << Riffer::StreamEvents::TextDelta.new(text) << Riffer::StreamEvents::TextDone.new(text)
        end
      end

      ScriptedProvider.register { provider }
      turn

      assert_equal([[:text, "One."], [:answer, "Two."]], output.rest)
    end

    it "ends no text when the model writes none" do
      ScriptedProvider.answer_with({tool_calls: [{name: "clock", arguments: {}}]}, {content: "It is noon."})
      turn

      assert_equal([[:answer, "It is noon."]], output.rest)
    end

    it "passes on a notice" do
      ScriptedProvider.answer_with({content: "Noon."})
      noisy = Riffer::Rig.extension("test") { |rig| rig.on(:turn_end) { raise "no disk" } }
      turn(extensions: [noisy])

      assert_equal([[:text, "Noon."], [:notice, "turn_end hook failed: no disk"]], output.rest)
    end

    it "returns why the turn stopped" do
      ScriptedProvider.answer_with({content: "It is", finish_reason: :length})

      assert_equal(:length, turn)
    end
  end
end
