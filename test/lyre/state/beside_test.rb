# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::Beside do
  let(:dir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(dir) }

  describe "#hold_writes" do
    it "names the folder and lets nobody write to it until its block ends" do
      writes = Lyre::State::WriteLock.new(dir, patience: 0)
      write = lambda do
        writes.share { :written }
      rescue Errno::ETIMEDOUT
        :refused
      end

      held = Lyre::State::Beside.new(dir, writes).hold_writes { |path| [path, write.call] }

      assert_equal([[dir, :refused], :written], [held, write.call])
    end
  end

  describe "#profile_skills" do
    let(:beside) { Lyre::State::Beside.new(dir, Lyre::State::WriteLock.new(dir)) }

    it "has none before a Lyre has run" do
      assert_empty(beside.profile_skills)
    end

    it "has the names that the last Lyre has kept" do
      profile = Lyre::Profile.new("/nowhere")
      Lyre::State.open(dir, profile:) { |state|
        [["old"], %w[greet plan]].each { |names| state.keep_profile_skills(names) }
      }

      assert_equal(%w[greet plan], beside.profile_skills)
    end
  end

  describe "#sign_ins" do
    it "has the sign-ins that another Lyre uses" do
      Lyre::State.open(dir, profile: Lyre::Profile.new("/nowhere")) do |state|
        Lyre::State::Beside.new(dir, Lyre::State::WriteLock.new(dir)).sign_ins.change("calendar") { {"url" => "a"} }

        assert_equal({"url" => "a"}, state.sign_ins.read("calendar"))
      end
    end
  end
end
