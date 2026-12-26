# frozen_string_literal: true

require "test_helper"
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
end
