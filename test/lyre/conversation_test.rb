# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/recorded_output"

describe Lyre::Conversation do
  let(:folder) { ConversationFolder.new }
  let(:output) { RecordedOutput.new }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def turn(conversation, text, stopped: -> { false }) = conversation.turn(text, output, stopped:)

  def contents(call) = ConversationFolder.texts(call.fetch(:messages).drop(1))

  describe "#turn" do
    it "saves the message and the answer" do
      ScriptedProvider.answer_with({content: "It is noon."})
      folder.open { |conversation| turn(conversation, "What time is it?") }

      assert_equal(["What time is it?", "It is noon."], folder.said)
    end

    it "continues the saved conversation" do
      ScriptedProvider.answer_with({content: "It is noon."})
      folder.open { |conversation| turn(conversation, "What time is it?") }
      provider = ScriptedProvider.answer_with({content: "Yes."})
      folder.open { |conversation| turn(conversation, "Sure?") }

      assert_equal(["What time is it?", "It is noon.", "Sure?"], contents(provider.calls.first))
    end

    it "cancels a turn that was stopped before it began, after saving the message" do
      ScriptedProvider.answer_with({content: "It is noon."})
      reason = folder.open { |conversation| turn(conversation, "What time is it?", stopped: -> { true }) }

      assert_equal([:cancelled, "What time is it?"], [reason, folder.said.first])
    end
  end

  describe "#cancel" do
    it "does nothing before the first turn" do
      ScriptedProvider.answer_with({content: "Hello."})

      assert_nil(folder.open(&:cancel))
    end
  end

  describe "#close" do
    it "lets the next turn continue the conversation" do
      provider = ScriptedProvider.answer_with({content: "It is noon."}, {content: "Yes."})
      open = folder.open do |conversation|
        turn(conversation, "What time is it?")
        conversation.close
        [conversation.open?, turn(conversation, "Sure?"), conversation.open?]
      end

      assert_equal(
        [[false, :completed, true], ["What time is it?", "It is noon.", "Sure?"]],
        [open, contents(provider.calls.last)]
      )
    end
  end
end
