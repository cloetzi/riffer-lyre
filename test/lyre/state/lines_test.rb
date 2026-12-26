# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::State::Lines do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "lines.jsonl") }

  after { FileUtils.remove_entry(dir) }

  describe ".append" do
    it "refuses to start a file unless told to" do
      assert_raises(Errno::ENOENT) { Lyre::State::Lines.append(path, {a: 1}, create: false) }
    end

    it "loses only the line that a crash cut off" do
      Lyre::State::Lines.append(path, {a: 1}, create: true)
      File.write(path, "{\"a\":", mode: "a")
      Lyre::State::Lines.append(path, {a: 2}, create: false)

      assert_equal([{a: 1}, {a: 2}], Lyre::State::Lines.read(path).to_a)
    end

    it "keeps the file to its own user" do
      Lyre::State::Lines.append(path, {a: 1}, create: true)

      assert_equal(0o600, File.stat(path).mode & 0o777)
    end
  end
end
