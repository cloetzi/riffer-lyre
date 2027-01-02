# frozen_string_literal: true

require "test_helper"

describe Lyre::TimeStamp do
  describe ".owner_prompt" do
    it "puts the local day and time in front and keeps the owner's own words" do
      prompt = Lyre::TimeZone.use("America/New_York") do
        Lyre::TimeStamp.owner_prompt("Tomorrow?", sent_at: Time.utc(2026, 12, 26, 1, 15), ref: "$1")
      end

      assert_equal(
        Lyre::Prompt.new(
          text: "[Fri 2026-12-25 20:15] Tomorrow?",
          source: "owner",
          ref: "$1",
          said: "Tomorrow?",
          attachments: []
        ),
        prompt
      )
    end
  end
end
