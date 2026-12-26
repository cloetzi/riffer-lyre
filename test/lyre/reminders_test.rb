# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/reminders"

describe Lyre::Reminders do
  let(:folder) { LearnedFolder.new }
  let(:reminders) { Lyre::Reminders.new(folder.learned) }
  let(:call) { Reminders.build(cron: "0 9 * * *", text: "Call") }

  after { folder.remove }

  def saved = reminders.all.map(&:reminder)

  describe "#all" do
    it "leaves out what it does not understand, and more than there may be" do
      folder.add("jobs.yml", "- at: soon")
      51.times { |index| reminders.add(call.with(text: "Call #{index}"), episode: "a") }

      assert_equal(["Call 0", 50], [saved.first.text, saved.size])
    end

    it "gives each one an id that stays" do
      reminders.add(call, episode: "a")
      before = reminders.all
      reminders.add(call.with(text: "Eat"), episode: "a")

      assert_equal([before.first, 2], [reminders.all.first, reminders.all.map(&:id).uniq.size])
    end
  end

  describe "#add" do
    it "is logged with the episode it came from" do
      change = reminders.add(call, episode: "a")

      assert_equal([[call], "a", "model"], [saved, change.episode, change.source])
    end
  end

  describe "#replace" do
    it "puts the new one in the place of the old one" do
      reminders.add(call, episode: "a")
      reminders.replace(reminders.all.first, call.with(text: "Eat"), episode: "a")

      assert_equal([call.with(text: "Eat")], saved)
    end
  end

  describe "#remove" do
    it "takes one away, which can be undone" do
      reminders.add(call, episode: "a")
      change = reminders.remove(reminders.all.first, source: "lyre")
      after = saved
      folder.learned.undo(change.id, source: "owner")

      assert_equal([[], [call]], [after, saved])
    end
  end
end
