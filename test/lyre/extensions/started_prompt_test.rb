# frozen_string_literal: true

require "test_helper"

describe Lyre::Extensions::StartedPrompt do
  describe ".section" do
    def shown(message) = Lyre::Extensions::StartedPrompt.section(:memory, [message])

    it "knows nothing of an episode that has not started" do
      assert_nil(shown(Riffer::Messages::User.new("Hello")))
    end

    it "is empty when the episode started without facts" do
      assert_equal("", shown(Riffer::Messages::System.new("Be terse.")))
    end

    it "finds the facts in the system message" do
      section = Riffer::Rig::Runtime::SystemPrompt.section(:memory, "- Tea")

      assert_equal("- Tea", shown(Riffer::Messages::System.new("Be terse.\n\n#{section}")))
    end
  end
end
