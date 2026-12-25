# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::Config::ReadOnly do
  describe ".first_writable" do
    let(:root) { Dir.mktmpdir }
    let(:profile) { File.join(root, "example") }
    let(:shared) { File.join(root, "_shared") }
    let(:settings) { File.join(profile, ".riffer", "settings.json") }

    before do
      FileUtils.mkdir_p([File.dirname(settings), shared])
      FileUtils.touch([settings, File.join(shared, "settings.json")])
    end

    after { FileUtils.remove_entry(root) }

    def first_writable(*writable)
      Lyre::Config::ReadOnly.first_writable(profile, writable: -> (path) { writable.include?(path) })
    end

    it "returns the profile folder when it is writable" do
      assert_equal(profile, first_writable(settings, profile))
    end

    it "returns nothing when everything is read-only" do
      assert_nil(first_writable)
    end

    it "returns nothing when there is no shared folder" do
      FileUtils.remove_entry(shared)

      assert_nil(first_writable)
    end

    it "returns nothing when a link leads back to a folder above it" do
      File.symlink(profile, File.join(profile, "loop"))

      assert_nil(first_writable)
    end

    it "returns a writable folder inside a read-only one" do
      assert_equal(File.dirname(settings), first_writable(File.dirname(settings)))
    end

    it "returns a writable file inside read-only folders" do
      assert_equal(settings, first_writable(settings))
    end

    it "returns a writable file in the shared folder" do
      assert_equal(File.join(shared, "settings.json"), first_writable(File.join(shared, "settings.json")))
    end

    it "returns a writable file in a folder that a link leads to" do
      outside = FileUtils.mkdir_p(File.join(root, "outside")).first
      FileUtils.touch(File.join(outside, "SKILL.md"))
      File.symlink(outside, File.join(profile, "skills"))

      assert_equal(File.join(profile, "skills", "SKILL.md"), first_writable(File.join(profile, "skills", "SKILL.md")))
    end

    it "asks the system what is writable by default" do
      assert_equal(profile, Lyre::Config::ReadOnly.first_writable(profile))
    end
  end

  describe ".problem" do
    it "names the path and how to fix it" do
      assert_equal(
        "profiles/example: Lyre can write to this, so it could change its own settings; " \
          "mount the profile and _shared read-only, or pass --dev while developing",
        Lyre::Config::ReadOnly.problem("profiles/example")
      )
    end
  end
end
