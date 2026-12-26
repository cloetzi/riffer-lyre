# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::TextFile do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "AGENTS.md") }

  after { FileUtils.remove_entry(dir) }

  def read(**) = Lyre::TextFile.read(path, "example/AGENTS.md", **)

  def with_default_external(encoding)
    previous = Encoding.default_external
    Encoding.default_external = encoding
    yield
  ensure
    Encoding.default_external = previous
  end

  describe ".read" do
    it "returns the problem when the text is not UTF-8" do
      File.binwrite(path, "caf\xE9")

      assert_equal([nil, ["example/AGENTS.md: is not UTF-8 text"]], read)
    end

    it "returns the text as UTF-8 whatever the locale's encoding" do
      File.write(path, "Dis café.")

      assert_equal(["Dis café.", []], with_default_external(Encoding::US_ASCII) { read })
    end

    it "returns the problem when the file is missing" do
      assert_equal([nil, ["example/AGENTS.md: file is missing"]], read)
    end

    it "returns no problem when a file that is not required is missing" do
      assert_equal([nil, []], read(required: false))
    end

    it "returns the problem when the file is a folder" do
      Dir.mkdir(path)

      assert_equal([nil, ["example/AGENTS.md: cannot be read: Is a directory"]], read)
    end
  end
end
