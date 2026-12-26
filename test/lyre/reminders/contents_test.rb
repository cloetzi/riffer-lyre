# frozen_string_literal: true

require "test_helper"
require "support/reminders"

describe Lyre::Reminders::Contents do
  let(:fixed) { Reminders.build(cron: "0 9 * * *", text: "Eat") }
  let(:task) { Reminders.build(cron: "0 9 * * *", prompt: "Look") }
  let(:check_in) { Reminders.build(cron: "0 9 * * *", text: "Did you run?", about: "I want to run every day") }

  describe ".text" do
    it "is only there for a message that needs no model" do
      assert_equal(["Eat", nil, nil], [fixed, task, check_in].map { |one| Lyre::Reminders::Contents.text(one) })
    end
  end

  describe ".prompt" do
    it "is what a task says" do
      assert_equal([nil, "Look"], [fixed, task].map { |one| Lyre::Reminders::Contents.prompt(one) })
    end

    it "has the owner's words for a check-in, but not the question, because a small model would only repeat it" do
      prompt = Lyre::Reminders::Contents.prompt(check_in)

      assert_equal(["I want to run every day", nil], [prompt[/said: "(.*)"/, 1], prompt[/Did you run/]])
    end
  end

  describe ".repeated_prompt" do
    it "says when a task may stay silent" do
      silent = "Look\n\nIf there is nothing to tell the owner, answer only NOTHING."

      assert_equal(
        [nil, silent, Lyre::Reminders::Contents.prompt(check_in)],
        [fixed, task, check_in].map { |one| Lyre::Reminders::Contents.repeated_prompt(one) }
      )
    end
  end
end
