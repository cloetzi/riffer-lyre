# frozen_string_literal: true

require "test_helper"
require "support/scripted_provider"

describe Lyre::Joining do
  after { ScriptedProvider.unregister }

  describe ".extension" do
    it "sends no request when the turn was stopped" do
      provider = ScriptedProvider.answer_with({content: "One."})
      extension = Lyre::Joining.extension { |_messages| nil }
      Riffer::Rig::Runtime.new("scripted/model", extensions: [extension], cwd: "/profile").ask("First")

      assert_empty(provider.calls)
    end

    it "adds messages to the next request and to the history" do
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      joining = [[Riffer::Messages::User.new("Second")]]
      extension = Lyre::Joining.extension { |messages| messages + joining.shift.to_a }
      runtime = Riffer::Rig::Runtime.new("scripted/model", extensions: [extension], cwd: "/profile")
      %w[First Third].each { |text| runtime.ask(text) }
      sent = provider.calls.map { |call|
        call.fetch(:messages).drop(1).map { |message| Riffer::Messages::Base.from_hash(message).content.strip }
      }

      assert_equal([["First\n\nSecond"], ["First\n\nSecond", "One.", "Third"]], sent)
    end
  end
end
