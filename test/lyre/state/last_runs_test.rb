# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::State::LastRuns do
  let(:dir) { Dir.mktmpdir }
  let(:first) { Time.utc(2026, 12, 25, 7, 30) }
  let(:later) { Time.utc(2026, 12, 26, 7, 30, 0.5r) }

  after { FileUtils.remove_entry(dir) }

  def open = Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir))

  describe "#watch" do
    it "counts a new job from the time it was first seen, and keeps what it knows about an old one" do
      open.watch(["brief"], first)
      open.watch(%w[brief check], later)

      assert_equal([first, later], %w[brief check].map { |name| open.last_at(name) })
    end

    it "forgets a job that is gone, so that one with its name starts afresh" do
      open.watch(["brief"], first)
      open.watch([], first)
      open.watch(["brief"], later)

      assert_equal(later, open.last_at("brief"))
    end
  end

  describe "#last_told" do
    it "is nothing for a job that has told nothing yet" do
      open.watch(["brief"], first)

      assert_equal([nil, nil], %w[brief gone].map { |name| open.last_told(name) })
    end
  end

  describe "#start" do
    it "ignores a job that is not watched any more" do
      open.watch(["brief"], first)
      open.start("gone", later)

      assert_nil(open.last_at("gone"))
    end

    it "keeps the time over a restart, and what the job told before" do
      open.watch(["brief"], first)
      open.tell("brief", "Rain at noon.", first)
      open.start("brief", later)

      assert_equal(
        [later, Lyre::State::LastRuns::Told.new(text: "Rain at noon.", at: first)],
        [open.last_at("brief"), open.last_told("brief")]
      )
    end
  end
end
