# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "json"
require "support/sealed_backup"
require "tmpdir"

describe Lyre::Backup::Archive do
  describe ".write" do
    it "writes each file after a line with its path and its size" do
      out = StringIO.new
      Dir.mktmpdir do |folder|
        File.write(File.join(folder, "b"), "")
        File.write(File.join(folder, "a"), "Grün")
        Lyre::Backup::Archive.write(folder, out)
      end

      assert_equal(
        "{\"type\":\"file\",\"path\":\"a\",\"size\":5}\nGrün{\"type\":\"file\",\"path\":\"b\",\"size\":0}\n",
        out.string.force_encoding(Encoding::UTF_8)
      )
    end
  end

  describe ".read" do
    let(:folder) { Dir.mktmpdir }

    after { FileUtils.remove_entry(folder) }

    def read(text)
      Lyre::Backup::Archive.read(SealedBackup.open(SealedBackup.write(text)), folder, allowed: %w[state])
    end

    def entry(path, content = "", type: "file")
      "#{JSON.generate({type:, path:, size: content.bytesize})}\n#{content}"
    end

    it "refuses content that is no list of files" do
      assert_equal(
        "it holds a list of files that no Lyre wrote",
        SealedBackup.problem { read("hello\n") }
      )
    end

    %w[link folder].each do |type|
      it "refuses a #{type}" do
        assert_equal(
          "it holds something other than files",
          SealedBackup.problem { read(entry("state/a", type:)) }
        )
      end
    end

    [
      "/etc/passwd",
      "state",
      "other/a",
      "state/../../a",
      "state//a",
      "state/./a",
      "state/",
      "state/a\0b",
      ""
    ].each do |path|
      it "refuses the path #{path.inspect}" do
        assert_equal("it holds a file for another place", SealedBackup.problem { read(entry(path)) })
      end
    end

    it "refuses a file that comes twice" do
      assert_equal(
        "it holds the same file twice",
        SealedBackup.problem { read(entry("state/a", "1") + entry("state/a", "2")) }
      )
    end

    it "writes what was written, for its own user only" do
      large = Random.new(1).bytes(150_000)
      read(entry("state/empty") + entry("state/deep/large", large))
      paths = %w[empty deep/large].map { |name| File.join(folder, "state", name) }

      assert_equal(
        [["".b, 0o600], [large, 0o600]],
        paths.map { |path| [File.binread(path), File.stat(path).mode & 0o777] }
      )
    end
  end
end
