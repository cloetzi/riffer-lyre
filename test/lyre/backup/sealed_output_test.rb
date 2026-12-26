# frozen_string_literal: true

require "test_helper"
require "support/sealed_backup"

describe Lyre::Backup::SealedOutput do
  let(:size) { Lyre::Backup::Block::SIZE }

  def sealed_bytes(*texts)
    bytes = SealedBackup.write(*texts)
    bytes.bytesize - bytes.index("\n") - 1
  end

  it "writes one block for nothing, and for a full one" do
    tag = Lyre::Backup::Block::TAG_SIZE

    assert_equal([tag, size + tag], [sealed_bytes, sealed_bytes("a" * size)])
  end

  it "says how many bytes it took" do
    sealed = Lyre::Backup::SealedOutput.new(StringIO.new("".b), Lyre::Backup::Block.new("k" * 32, ""))

    assert_equal(3, sealed.write("ü", "a"))
  end
end
