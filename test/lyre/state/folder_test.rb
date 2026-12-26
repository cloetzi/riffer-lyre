# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::Folder do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:profile_dir) { FileUtils.mkdir_p(File.join(root, "profiles", "example")).first }
  let(:path) { File.join(root, "state") }

  after { FileUtils.remove_entry(root) }

  describe ".refusal" do
    let(:inside) { "the state folder cannot be inside the profile or _shared, because Lyre may not write to them" }

    def refusal(path = self.path(), **)
      Lyre::State::Folder.refusal(path, profile: Lyre::Profile.new(profile_dir), **)
    end

    def refusal_with_mode(mode)
      Dir.mkdir(path)
      File.chmod(mode, path)
      refusal
    end

    it "refuses the profile folder" do
      assert_equal(inside, refusal(profile_dir))
    end

    it "refuses a folder inside the profile" do
      assert_equal(inside, refusal(File.join(profile_dir, "state")))
    end

    it "refuses a folder inside the profile that is reached through a link" do
      link = File.join(root, "link")
      File.symlink(profile_dir, link)

      assert_equal(
        inside,
        Lyre::State::Folder.refusal(File.join(profile_dir, "state"), profile: Lyre::Profile.new(link))
      )
    end

    it "refuses the shared folder even when it does not exist yet" do
      assert_equal(inside, refusal(File.join(root, "profiles", "_shared")))
    end

    it "accepts a folder that does not exist yet" do
      assert_nil(refusal)
    end

    it "accepts a folder whose name starts like the profile's" do
      assert_nil(refusal("#{profile_dir}-state"))
    end

    it "refuses a file" do
      FileUtils.touch(path)

      assert_equal("the state folder is not a folder", refusal)
    end

    it "refuses a folder of another user" do
      Dir.mkdir(path, 0o700)
      theirs = File.stat(path)
      theirs.define_singleton_method(:owned?) { false }

      assert_equal("the state folder belongs to another user", refusal(stat: -> (_) { theirs }))
    end

    [0o740, 0o720, 0o704, 0o702].each do |mode|
      it "refuses a folder with mode #{mode.to_s(8)}" do
        assert_equal("other users can open the state folder; run chmod 700 on it", refusal_with_mode(mode))
      end
    end

    it "accepts a folder that only its own user can open" do
      assert_nil(refusal_with_mode(0o700))
    end
  end

  describe ".create" do
    it "closes an existing folder to other users" do
      Dir.mkdir(path)
      File.chmod(0o755, path)
      Lyre::State::Folder.create(path)

      assert_equal(0o700, File.stat(path).mode & 0o777)
    end
  end

  describe ".lock" do
    before { Dir.mkdir(path) }

    it "locks the folder again once the lock is closed" do
      Lyre::State::Folder.lock(path).close
      held = Lyre::State::Folder.lock(path)

      refute_nil(held)
    ensure
      held&.close
    end

    it "returns nothing while the folder is locked" do
      held = Lyre::State::Folder.lock(path)

      assert_nil(Lyre::State::Folder.lock(path))
    ensure
      held.close
    end
  end
end
