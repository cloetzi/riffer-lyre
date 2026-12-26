# frozen_string_literal: true

require "test_helper"
require "support/sealed_backup"

describe Lyre::Backup::Block do
  let(:block) { Lyre::Backup::Block.new("k" * 32, "start") }
  let(:sealed) { block.seal(2 ** 33, "Hello", last: false) }

  def problem(number: 2 ** 33, bytes: sealed, last: false, block: self.block())
    SealedBackup.problem { block.open(number, bytes, last:) }
  end

  it "opens what it sealed, also nothing" do
    empty = block.seal(0, "", last: true)

    assert_equal(["Hello", ""], [block.open(2 ** 33, sealed, last: false), block.open(0, empty, last: true)])
  end

  it "does not show the content" do
    refute_includes(sealed, "Hello")
  end

  it "refuses a block that is shorter than its tag" do
    assert_equal("it is cut off", problem(bytes: "short"))
  end

  it "refuses another place, another mark, another start and another byte" do
    other_start = Lyre::Backup::Block.new("k" * 32, "other")
    changed = sealed.dup.tap { |bytes| bytes.setbyte(0, bytes.getbyte(0) ^ 1) }
    problems = [
      problem(number: 0),
      problem(last: true),
      problem(block: other_start),
      problem(bytes: changed)
    ]

    assert_equal(["it was changed or cut off"] * 4, problems)
  end
end
