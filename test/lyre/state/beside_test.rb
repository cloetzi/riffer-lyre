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
end
