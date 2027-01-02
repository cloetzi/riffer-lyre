# frozen_string_literal: true

require "test_helper"
require "sandbox"
require "tmpdir"

describe Sandbox::Folders do
  let(:dir) { Dir.mktmpdir }
  let(:root) { File.join(dir, "workspaces").tap { |path| Dir.mkdir(path) } }
  let(:folders) { Sandbox::Folders.new(root) }
  let(:outside) { File.join(dir, "outside").tap { |path| File.write(path, "secret") } }

  after { FileUtils.remove_entry(dir) }

  def leading_out
    folders.make("a")
    FileUtils.ln_s(outside, File.join(folders.path("a"), "link"))
    FileUtils.ln_s(dir, File.join(folders.path("a"), "folder"))
    folders.make("b")
    folders.remove("b")
    FileUtils.ln_s(dir, folders.path("b"))
    [
      *["", "/", "link", "folder/outside", "../../outside", "./x", "x//y", "x/", outside, "x\0"].map { |name|
        ["a", name]
      },
      %w[b outside]
    ]
  end

  describe "#exist?" do
    it "doesn't take a link for a workspace" do
      folders.make("a")
      FileUtils.ln_s(dir, folders.path("b"))

      assert_equal([true, false, false], %w[a b c].map { |name| folders.exist?(name) })
    end
  end

  describe "#make" do
    it "replaces what is in the way of the folder and leaves what it links to" do
      outside
      FileUtils.ln_s(dir, folders.path("a"))
      folders.make("a")

      assert_equal([true, true], [folders.exist?("a"), File.exist?(outside)])
    end
  end

  describe "#store" do
    it "refuses each path that leads out of the workspace" do
      problems = leading_out.map { |workspace, name| folders.store(workspace, name, "x") }

      assert_equal([[Sandbox::Folders::OUTSIDE], "secret"], [problems.uniq, File.read(outside)])
    end

    it "writes the bytes, also into a folder that isn't there yet" do
      folders.make("a")
      problem = folders.store("a", "data/x.bin", "\xFF\n".b)

      assert_equal([nil, "\xFF\n".b], [problem, File.binread(File.join(folders.path("a"), "data/x.bin"))])
    end

    it "says that the disk is full and leaves no half file" do
      skip("needs Linux") unless File.exist?("/dev/full")
      folders.make("a")
      full = Sandbox::Folders.new(
        root,
        write: lambda { |path, _bytes|
          File.write(path, "x") && File.write("/dev/full", "x")
        }
      )

      assert_equal(
        [Sandbox::Folders::FULL, []],
        [full.store("a", "x", "xx"), Dir.children(folders.path("a"))]
      )
    end
  end

  describe "#read" do
    it "refuses each path that leads out of the workspace" do
      assert_equal([["", Sandbox::Folders::OUTSIDE]], leading_out.map { |place| folders.read(*place) }.uniq)
    end

    it "says that there is no file, also for a folder or a pipe, which would never end" do
      folders.make("a")
      folders.store("a", "data/x", "x")
      File.mkfifo(File.join(folders.path("a"), "pipe"))

      assert_equal([["", Sandbox::Folders::NO_FILE]], %w[gone data pipe].map { |name| folders.read("a", name) }.uniq)
    end

    it "refuses a file that is too large" do
      folders.make("a")
      folders.store("a", "x", "")
      File.truncate(File.join(folders.path("a"), "x"), Sandbox::LARGEST_FILE + 1)

      assert_equal(["", Sandbox::Folders::TOO_LARGE], folders.read("a", "x"))
    end

    it "gives the bytes" do
      folders.make("a")
      folders.store("a", "x", "\xFF\n".b)

      assert_equal(["\xFF\n".b, nil], folders.read("a", "x"))
    end
  end

  describe "#missing" do
    it "has only names where a file can still go" do
      before = folders.missing("a", ["received/x"])
      folders.store("a", "received/x", "x")
      Dir.mkdir(File.join(root, "a/folder"))
      File.symlink("/nowhere", File.join(root, "a/link"))

      assert_equal(
        [["received/x"], ["received/y"]],
        [before, folders.missing("a", %w[received/x received/y received/x/y folder link ../b])]
      )
    end
  end

  describe "#remove" do
    it "does nothing when there is no workspace" do
      assert_nil(folders.remove("a"))
    end

    it "removes folders that the code has locked, and nothing that they link to" do
      folders.make("a")
      folders.store("a", "locked/x", "x")
      FileUtils.ln_s(outside, File.join(folders.path("a"), "link"))
      File.chmod(0, File.join(folders.path("a"), "locked"), folders.path("a"))
      folders.remove("a")

      assert_equal([[], "secret"], [Dir.children(root), File.read(outside)])
    end
  end

  describe "#keep" do
    it "removes the other workspaces and whatever else the code left beside them" do
      %w[a b].each { |name| folders.make(name) }
      File.write(File.join(root, ".hidden"), "x")
      folders.keep(["b"])

      assert_equal(["b"], Dir.children(root))
    end
  end
end
