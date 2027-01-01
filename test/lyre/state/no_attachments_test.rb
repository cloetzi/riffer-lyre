# frozen_string_literal: true

require "test_helper"

describe Lyre::State::NoAttachments do
  describe ".add" do
    it "gives each message and prompt an empty list, and leaves other lines alone" do
      lines = [
        {type: "received", text: "Hi"},
        {type: "run", prompt: {text: "Hi"}},
        {type: "joined", prompt: {text: "Hi"}},
        {type: "started", prompts: [{text: "Hi"}]},
        {type: "position", position: "s1"}
      ]
      prompt = {text: "Hi", attachments: []}

      assert_equal(
        [
          {type: "received", **prompt},
          {type: "run", prompt:},
          {type: "joined", prompt:},
          {type: "started", prompts: [prompt]},
          {type: "position", position: "s1"}
        ],
        Lyre::State::NoAttachments.add(lines)
      )
    end
  end
end
