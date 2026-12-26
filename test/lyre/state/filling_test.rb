# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::Filling do
  let(:dir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(dir) }

  describe ".unfinished" do
    it "finds what a killed restore left behind" do
      before = Lyre::State::Filling.unfinished(dir)
      FileUtils.mkdir(File.join(dir, ".restoring"))

      assert_equal(
        [nil, "a restore into it did not finish; delete everything in it and restore again"],
        [before, Lyre::State::Filling.unfinished(dir)]
      )
    end
  end

  describe ".refusal" do
    it "refuses a folder with anything in it" do
      File.write(File.join(dir, "notes"), "")

      assert_equal("it is not empty, and a restore never replaces anything", Lyre::State::Filling.refusal(dir))
    end

    it "accepts a folder with only a lock and what a new disk has" do
      File.write(File.join(dir, "lock"), "")
      FileUtils.mkdir(File.join(dir, "lost+found"))

      assert_nil(Lyre::State::Filling.refusal(dir))
    end
  end

  describe ".call" do
    it "leaves nothing behind when the block fails" do
      catch(:failed) do
        Lyre::State::Filling.call(dir) do |inside|
          File.write(File.join(inside, "a"), "")
          throw(:failed)
        end
      end

      assert_empty(Dir.children(dir))
    end

    it "puts nothing into its place before the block is done" do
      during = nil
      Lyre::State::Filling.call(dir) do |inside|
        FileUtils.mkdir(File.join(inside, "folder"))
        File.write(File.join(inside, "a"), "")
        during = Dir.children(dir)
      end

      assert_equal([[".restoring"], %w[a folder]], [during, Dir.children(dir).sort])
    end
  end
end
