# frozen_string_literal: true

require "test_helper"
require "support/saved_messages"

describe Lyre::Recall::Said do
  describe ".in" do
    def texts(*entries) = Lyre::Recall::Said.in(entries).map(&:text)

    it "leaves out a message that was taken back" do
      withdrawal = Lyre::State::Withdrawal.new(ref: "$1", recorded_at: "2026-06-12T18:16:00.000Z")

      assert_empty(texts(SavedMessages.build("owner", "Hello", ref: "$1"), withdrawal))
    end

    it "leaves out Lyre's own lines" do
      assert_empty(texts(Lyre::State::Line.new(text: "Stopped.", recorded_at: "2026-06-12T18:15:00.000Z")))
    end

    it "leaves out carried copies" do
      assert_empty(texts(SavedMessages.build("owner", "Hello", carried: true)))
    end

    it "leaves out what tools and jobs said" do
      result = SavedMessages.build("tool", "42", tool_call_id: "1", name: "answer")

      assert_empty(texts(result, SavedMessages.build("job", "What is on today?")))
    end

    it "leaves out a message without text" do
      assert_empty(texts(SavedMessages.build("model", " ")))
    end

    it "takes the owner's own words rather than the text for the model" do
      assert_equal(["Hello"], texts(SavedMessages.build("owner", "[Fri 2026-06-12 20:15] Hello", said: "Hello")))
    end

    it "gives the source, the local time and the folded text" do
      message = Lyre::Recall::Said.in([SavedMessages.build("model", "Café")]).fetch(0)
      local = Time.utc(2026, 6, 12, 18, 15).getlocal

      assert_equal(
        ["model", local, local.utc_offset, "cafe"],
        [message.source, message.time, message.time.utc_offset, message.folded]
      )
    end
  end
end
