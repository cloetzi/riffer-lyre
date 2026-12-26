# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::Backup::Differences do
  let(:root) { Dir.mktmpdir }

  after { FileUtils.remove_entry(root) }

  def folder(name, files)
    path = File.join(root, name)
    FileUtils.mkdir(path)
    files.each { |file, content| File.write(File.join(path, file), content) }
    path
  end

  describe ".between" do
    it "names the files that changed, are gone or are new" do
      old = folder("old", "same" => "1", "changed" => "1", "gone" => "")
      new = folder("new", "same" => "1", "changed" => "2", "new" => "")

      assert_equal(%w[changed gone new], Lyre::Backup::Differences.between(old, new))
    end
  end
end
