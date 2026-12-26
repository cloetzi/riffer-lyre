# frozen_string_literal: true

require "test_helper"

describe Lyre::FullContext do
  describe ".or_stop_reason" do
    it "passes on another failure" do
      assert_raises(Riffer::Error) { Lyre::FullContext.or_stop_reason { raise Riffer::Error, "overloaded" } }
    end

    it "is the stop reason of a full context when the model refuses the request" do
      stop_reason = Lyre::FullContext.or_stop_reason { raise Riffer::Error, "prompt is too long" }

      assert_equal(:context_window, stop_reason)
    end

    it "is the stop reason of the block" do
      assert_equal(:completed, Lyre::FullContext.or_stop_reason { :completed })
    end
  end

  describe ".reported_by?" do
    [
      "prompt is too long: 208310 tokens > 200000 maximum",
      "request (259 tokens) exceeds the available context size (256 tokens), try increasing it",
      "This model's maximum context length is 8192 tokens.",
      "Your input exceeds the context window of this model.",
      "context_length_exceeded",
      "The input token count (9) exceeds the maximum number of tokens allowed (8).",
      "Input is too long for requested model."
    ].each do |message|
      it "recognises #{message.inspect}" do
        assert(Lyre::FullContext.reported_by?(Riffer::Error.new("API error (400): #{message}")))
      end
    end

    it "does not take another failure for a full context" do
      refute(Lyre::FullContext.reported_by?(Riffer::Error.new("API error (429): too many tokens per minute")))
    end
  end
end
