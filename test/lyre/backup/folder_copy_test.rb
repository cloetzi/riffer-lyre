# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::Backup::FolderCopy do
  let(:root) { Dir.mktmpdir }
  let(:from) { File.join(root, "from") }
  let(:to) { File.join(root, "to") }

  after { FileUtils.remove_entry(root) }

  def write(name, content, mode = "w")
    path = File.join(from, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content, mode:)
  end

  def copy(names = Lyre::Backup::FolderCopy.files(from), **) = Lyre::Backup::FolderCopy.call(from, to, names, **)

  def copied = Lyre::Backup::FolderCopy.files(to).to_h { |name| [name, File.read(File.join(to, name))] }

  describe ".call" do
    it "leaves out a file that has gone away since it was listed" do
      write("b", "two")
      copy(%w[a b])

      assert_equal({"b" => "two"}, copied)
    end

    it "copies again what changed, and removes what is gone" do
      %w[same grown gone].each { |name| write(name, name) }
      known = copy
      File.write(File.join(to, "same"), "not copied again")
      write("grown", " more", "a")
      write("folder/new", "new")
      File.delete(File.join(from, "gone"))
      copy(known:)

      assert_equal({"folder/new" => "new", "grown" => "grown more", "same" => "not copied again"}, copied)
    end
  end

  describe ".files" do
    def files(**) = Lyre::Backup::FolderCopy.files(from, **)

    it "is empty for a folder that is not there" do
      assert_empty(files)
    end

    it "leaves out what it is told, and only there" do
      %w[lock before-1/a runtime/matrix/keys runtime/sessions/a.jsonl deep/lock].each { |name| write(name, "") }

      assert_equal(
        %w[deep/lock runtime/sessions/a.jsonl],
        files(except: ["lock", "before-*", "runtime/matrix"])
      )
    end

    it "follows links, but not in a circle, and leaves out what is no file" do
      write("..data/skills/plan/SKILL.md", "")
      File.symlink("..data/skills", File.join(from, "skills"))
      File.symlink("..", File.join(from, "..data/up"))
      File.mkfifo(File.join(from, "pipe"))

      assert_equal(%w[..data/skills/plan/SKILL.md skills/plan/SKILL.md], files)
    end
  end
end
