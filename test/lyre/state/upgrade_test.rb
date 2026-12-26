# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::Upgrade do
  let(:dir) { Dir.mktmpdir }
  let(:mark) { migration { |line| {**line, marks: [*line[:marks], "first"]} } }
  let(:mark_again) { migration { |line| {**line, marks: [*line[:marks], "second"]} } }

  after { FileUtils.remove_entry(dir) }

  def migration(files: "runtime/sessions/*.jsonl", &change) = {files => -> (lines) { lines.map(&change) }}

  def write(name, content)
    path = File.join(dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def read(name) = File.read(File.join(dir, name))

  def update(*migrations) = Lyre::State::Upgrade.call(dir, migrations)

  describe ".call" do
    ["", "two\n", "0\n"].each do |content|
      it "refuses a version that says #{content.inspect}" do
        write("version", content)

        assert_equal("the file version in it does not hold a version number", update)
      end
    end

    it "refuses a folder of a newer Lyre and leaves it alone" do
      write("version", "3\n")

      assert_equal(
        ["a newer Lyre wrote it (version 3, this Lyre knows 2)", "3\n"],
        [update(mark), read("version")]
      )
    end

    it "gives an empty folder the current version" do
      update(mark)

      assert_equal("2\n", read("version"))
    end

    it "takes a folder without a version that was used before for version 1" do
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      update(mark)

      assert_equal(["2\n", "{\"id\":1,\"marks\":[\"first\"]}\n"], [read("version"), read("runtime/sessions/a.jsonl")])
    end

    it "leaves the files of the current version alone" do
      write("version", "2\n")
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      update(mark)

      assert_equal("{\"id\":1}\n", read("runtime/sessions/a.jsonl"))
    end

    it "runs only the migrations that a folder still needs" do
      write("version", "2\n")
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      update(mark, mark_again)

      assert_equal("{\"id\":1,\"marks\":[\"second\"]}\n", read("runtime/sessions/a.jsonl"))
    end

    it "runs the migrations of a file in their order" do
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      update(mark, mark_again)

      assert_equal("{\"id\":1,\"marks\":[\"first\",\"second\"]}\n", read("runtime/sessions/a.jsonl"))
    end

    it "changes and copies only the files that a migration names" do
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      write("runtime/journals/b.jsonl", "{\"id\":2}\n")
      write("runtime/matrix/store", "keys")
      update({**mark, **migration(files: "runtime/journals/*.jsonl") { |line| {**line, journal: true} }})

      assert_equal(
        ["{\"id\":1,\"marks\":[\"first\"]}\n", "{\"id\":2,\"journal\":true}\n", %w[journals sessions]],
        [
          read("runtime/sessions/a.jsonl"),
          read("runtime/journals/b.jsonl"),
          Dir.children(File.join(dir, "before-1/runtime")).sort
        ]
      )
    end

    it "keeps a copy of the files as they were, in place of an older copy" do
      write("before-1/runtime/sessions/old.jsonl", "{}\n")
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      update(mark)

      assert_equal(
        ["{\"id\":1}\n", ["a.jsonl"]],
        [
          read("before-1/runtime/sessions/a.jsonl"),
          Dir.children(File.join(dir, "before-1/runtime/sessions"))
        ]
      )
    end

    it "starts again from the copy after a migration was cut off" do
      write("runtime/sessions/a.jsonl", "{\"id\":1}\n")
      write("runtime/sessions/b.jsonl", "{\"id\":2}\n")
      cut_off = migration { |line| line[:id] == 2 ? raise(IOError, "cut off") : {**line, marks: ["cut"]} }
      begin
        update(cut_off)
      rescue IOError
        update(mark)
      end

      assert_equal(
        ["2\n", "{\"id\":1,\"marks\":[\"first\"]}\n", "{\"id\":2,\"marks\":[\"first\"]}\n", "{\"id\":1}\n"],
        [
          read("version"),
          read("runtime/sessions/a.jsonl"),
          read("runtime/sessions/b.jsonl"),
          read("before-1/runtime/sessions/a.jsonl")
        ]
      )
    end

    it "gives the copy its name when only that was cut off" do
      write("version", "2\n")
      write("before-1.unfinished/runtime/sessions/a.jsonl", "{\"id\":1}\n")
      update(mark)

      assert_equal(
        ["{\"id\":1}\n", false],
        [read("before-1/runtime/sessions/a.jsonl"), File.exist?(File.join(dir, "before-1.unfinished"))]
      )
    end
  end

  describe ".outdated" do
    def outdated(*migrations) = Lyre::State::Upgrade.outdated(dir, migrations)

    it "refuses a folder without any state" do
      assert_equal("no Lyre has used it yet", outdated)
    end

    [
      ["two\n", "the file version in it does not hold a version number"],
      ["3\n", "a newer Lyre wrote it (version 3, this Lyre knows 2)"],
      ["1\n", "an older Lyre wrote it; start this Lyre with it once"]
    ].each do |content, problem|
      it "refuses a version that says #{content.inspect}" do
        FileUtils.mkdir(File.join(dir, "runtime"))
        write("version", content)

        assert_equal(problem, outdated(mark))
      end
    end

    it "accepts the current version" do
      FileUtils.mkdir(File.join(dir, "runtime"))
      write("version", "2\n")

      assert_nil(outdated(mark))
    end
  end
end
