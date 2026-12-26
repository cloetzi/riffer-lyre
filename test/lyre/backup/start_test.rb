# frozen_string_literal: true

require "test_helper"
require "support/sealed_backup"

describe Lyre::Backup::Start do
  def problem(bytes, **) = SealedBackup.problem { SealedBackup.open(bytes, **) }

  describe ".read" do
    ["", "{}\n", "[]\n", "\x00\xFF".b, "a" * 10_000].each do |bytes|
      it "refuses #{bytes[0, 5].inspect}, which is no backup" do
        assert_equal("it is not a backup of Lyre", problem(bytes))
      end
    end

    it "refuses a format that it does not know" do
      later = SealedBackup.write("a").sub("\"version\":1", "\"version\":2")

      assert_equal("it has the format 2, and this Lyre knows only 1", problem(later))
    end

    it "names the versions and the profile, without the key" do
      start = Lyre::Backup::Start.read(StringIO.new(SealedBackup.write("a")))

      assert_equal([Lyre::VERSION, 2, "abc"], [start.lyre, start.state, start.fingerprint])
    end
  end

  describe "#open" do
    it "refuses another key" do
      assert_equal("the key is not the one it was made with", problem(SealedBackup.write("a"), secret: "other"))
    end

    it "opens what was written with the same key" do
      assert_equal("Hello", SealedBackup.open(SealedBackup.write("Hello")).read(5))
    end
  end
end
