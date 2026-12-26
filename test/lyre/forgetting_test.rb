# frozen_string_literal: true

require "test_helper"
require "support/forgetful_folder"

describe Lyre::Forgetting do
  let(:forgetful) { ForgetfulFolder.new }
  let(:forgetting) { forgetful.forgetting }
  let(:words) { "my sister Ann" }
  let(:out_of_reach) { Lyre::Forgetting::OUT_OF_REACH }

  after { forgetful.remove }

  def write(*days)
    lines = days.map do |day|
      message = {role: "user", content: words, source: "owner"}
      {type: "message", recorded_at: "2026-01-#{day}T12:00:00.000Z", message:}
    end

    forgetful.write("runtime/sessions/a.jsonl", *lines)
  end

  def left = forgetful.files_with(words)

  def answer(text, again: false, **) = forgetting.answer(OwnerPrompt.build(text, **), again:)

  describe "#drop" do
    it "drops the question" do
      write("02")
      forgetting.propose([words])
      forgetting.drop

      assert_equal([false, nil, 1], [forgetting.asked?, answer("yes"), left.size])
    end
  end

  describe "#propose" do
    def refusal(*quotes) = forgetting.propose(quotes).reason

    it "refuses no words" do
      assert_equal("each of the words must have at least 3 letters or digits", refusal)
    end

    it "refuses very short words, because too much could have them" do
      assert_equal("each of the words must have at least 3 letters or digits", refusal(words, "A, 1!"))
    end

    it "refuses words that stand nowhere" do
      assert_equal("no message and nothing you noted has them", refusal(words))
    end

    [
      [%w[02], "1 message, from 2 January 2026"],
      [%w[02 03], "2 messages, from 2 January 2026 and 3 January 2026"],
      [%w[02 03 05], "3 messages, from 3 days between 2 January 2026 and 5 January 2026"]
    ].each do |days, counted|
      it "asks about messages of #{days.size} days" do
        write(*days)

        assert_equal(
          "Should I delete everything with \"my sister Ann\"? That is #{counted}. " \
            "This can't be undone. Answer \"yes\" to delete.",
          forgetting.propose([words]).text
        )
      end
    end

    it "names everything that would go" do
      write("02")
      %w[memory/USER.md memory/MEMORY.md episodes/a.md].each { |file| forgetful.learn(file, words) }

      assert_includes(forgetting.propose([words]).text, "That is 1 message, 2 noted facts and 1 note, from")
    end
  end

  describe "#propose without a message" do
    it "names reminders and offers, and no days when it knows none" do
      forgetful.write("runtime/sessions/a.jsonl")
      path = File.join(forgetful.folder.dir, "learned/jobs.yml")
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "- cron: \"0 9 * * *\"\n  text: \"Call my sister Ann\"\n")

      assert_includes(forgetting.propose([words]).text, "That is 1 reminder. This")
    end
  end

  describe "#propose with several words" do
    it "names them all" do
      write("02")

      assert_includes(forgetting.propose([words, "Annie"]).text, "with \"my sister Ann\" or \"Annie\"?")
    end
  end

  describe "#answer" do
    before { write("02") }

    it "does nothing when nothing was asked" do
      assert_equal([nil, 1], [answer("Yes"), left.size])
    end

    it "takes no message as the answer that was written before the question and is sent again" do
      forgetting.propose([words])

      assert_equal([nil, nil, 1], [answer("yes", again: true), answer("yes"), left.size])
    end

    it "drops the question when a job runs, because the next yes can be about what the job says" do
      forgetting.propose([words])

      assert_equal([nil, nil, 1], [answer("yes", source: "job"), answer("yes"), left.size])
    end

    ["no", "yes, but not all", "What is the weather?"].each do |text|
      it "drops the question after #{text.inspect}" do
        forgetting.propose([words])

        assert_equal([nil, nil, 1], [answer(text), answer("yes"), left.size])
      end
    end

    it "deletes after a yes, and says what it can't reach" do
      forgetting.propose([words])

      assert_equal(["Deleted 1 message. #{out_of_reach}", []], [answer(" *Yes!* "), left])
    end

    it "reads the owner's own words when the text for the model holds more" do
      forgetting.propose([words])

      assert_equal("Deleted 1 message. #{out_of_reach}", answer("[context] yes", said: "yes"))
    end

    it "deletes when the yes is sent again because the deletion failed" do
      forgetting.propose([words])
      blocker = FileUtils.mkdir(File.join(forgetful.folder.dir, "runtime/sessions/a.jsonl.new")).first
      failed = begin
        answer("yes")
      rescue Errno::EISDIR
        :failed
      end

      FileUtils.rmdir(blocker)

      assert_equal([:failed, "Deleted 1 message. #{out_of_reach}", []], [failed, answer("yes", again: true), left])
    end
  end
end
