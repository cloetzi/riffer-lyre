# frozen_string_literal: true

require "test_helper"
require "support/fake_sandbox"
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

  describe "#delete with a sandbox" do
    let(:sandbox) { FakeSandbox.new }
    let(:forgetting) do
      folder = forgetful.folder
      workspaces = Lyre::Workspaces.new(sandbox, folder.eraser) { [] }
      Lyre::Forgetting.new(folder.eraser, folder.conversations, workspaces)
    end

    def delete
      write("02")
      forgetting.delete(forgetting.propose([words]))
    end

    it "resets it before it says so" do
      assert_equal(
        ["Deleted 1 message. #{Lyre::Forgetting::RUBY_RESET} #{out_of_reach}", [[:reset_all]]],
        [delete, sandbox.calls]
      )
    end

    it "says that the rest comes later while the sandbox is down" do
      sandbox.down = true

      assert_equal(
        ["Deleted 1 message. #{Lyre::Forgetting::RUBY_LATER} #{out_of_reach}", true],
        [delete, forgetful.folder.eraser.workspaces_left?]
      )
    end
  end

  describe "#delete" do
    it "deletes what was proposed, and says what it can't reach" do
      write("02")
      proposal = forgetting.propose([words])
      before = left.size

      assert_equal([1, "Deleted 1 message. #{out_of_reach}", []], [before, forgetting.delete(proposal), left])
    end
  end
end
