# frozen_string_literal: true

require "test_helper"
require "support/sealed_backup"

describe Lyre::Backup::SealedInput do
  let(:sealed_size) { Lyre::Backup::Block::SEALED_SIZE }
  let(:content) { Random.new(1).bytes((Lyre::Backup::Block::SIZE * 2) + 10) }
  let(:bytes) { SealedBackup.write(content) }
  let(:start) { bytes[0..bytes.index("\n")] }
  let(:blocks) { bytes.delete_prefix(start).unpack("a#{sealed_size}a#{sealed_size}a*") }

  def problem(*parts)
    SealedBackup.problem { SealedBackup.open(parts.join).read(content.bytesize) }
  end

  describe "#read" do
    it "refuses a file without its last block" do
      assert_equal("it was changed or cut off", problem(start, *blocks.first(2)))
    end

    it "refuses blocks in another order, and more than there were" do
      first, second, last = blocks

      assert_equal(
        ["it was changed or cut off"] * 2,
        [problem(start, second, first, last), problem(start, *blocks, last)]
      )
    end

    it "refuses a file put together from two" do
      other = SealedBackup.write(content)
      other_blocks = other.delete_prefix(other[0..other.index("\n")])

      assert_equal("it was changed or cut off", problem(start, blocks.first, other_blocks[sealed_size..]))
    end

    it "refuses to read more than there is" do
      assert_equal("it ends too early", SealedBackup.problem { SealedBackup.open(bytes).read(content.bytesize + 1) })
    end

    it "reads the content in pieces of any size" do
      input = SealedBackup.open(bytes)

      assert_equal(content, input.read(100_000) + input.read(content.bytesize - 100_000))
    end
  end

  describe "#line" do
    it "refuses a line without an end, or too long a one" do
      problems = [["abc", 10], ["abcdef\n", 3]].map do |text, max|
        SealedBackup.problem { SealedBackup.open(SealedBackup.write(text)).line(max) }
      end

      assert_equal(["it has a line without an end"] * 2, problems)
    end

    it "reads one line and leaves the rest" do
      input = SealedBackup.open(SealedBackup.write("one\ntwo"))

      assert_equal(%w[one two], [input.line(10), input.read(3)])
    end
  end

  describe "#finished?" do
    it "says whether everything was read" do
      input = SealedBackup.open(SealedBackup.write("a"))
      before = input.finished?
      input.read(1)

      assert_equal([false, true], [before, input.finished?])
    end
  end
end
