# frozen_string_literal: true

require "test_helper"
require "support/jobs"

describe Lyre::Schedule::Request do
  let(:now) { Time.utc(2026, 12, 25, 7, 30) }

  def at(time, text) = Lyre::TimeStamp.add(text, time)

  let(:request) {
    at(now, "Your scheduled job \"brief\" is due. The owner did not write this.\n\nWhat is on today?")
  }

  describe ".text" do
    it "says when, that it is a job, and what it asks" do
      assert_equal(request, Lyre::Schedule::Request.text("brief", "What is on today?", now))
    end
  end

  describe ".quiet_text" do
    it "is the same as in the chat when the job has told nothing yet" do
      assert_equal(request, Lyre::Schedule::Request.quiet_text(Jobs.build, now, nil))
    end

    it "adds what the job told last, and when" do
      told = Lyre::State::LastRuns::Told.new(text: "Rain at noon.", at: now - 3600)

      assert_equal(
        "#{request}\n\nThis is what the job last told the owner. Don't tell them the same again:\n" \
          "#{at(now - 3600, "Rain at noon.")}",
        Lyre::Schedule::Request.quiet_text(Jobs.build, now, told)
      )
    end
  end
end
