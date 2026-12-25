# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::Config::Mounts do
  describe ".read_only?" do
    def read_only?(mount, fdinfo: "pos:\t0\nmnt_id:\t42\nino:\t7\n")
      other = "4 1 0:1 / /other ro - ext4 /dev/vda ro\n"
      read = -> (path) { path == "/proc/self/mountinfo" ? other + mount : fdinfo }
      Lyre::Config::Mounts.read_only?(__FILE__, read:)
    end

    it "refuses a path when the system does not say which mount it is on" do
      refute(read_only?("42 1 0:2 / /profiles ro - ext4 /dev/vdb ro", fdinfo: "pos:\t0\n"))
    end

    it "refuses a path on a writable mount" do
      refute(read_only?("42 1 0:2 / /ro rw,relatime master:1 - overlay ro rw,lowerdir=/ro"))
    end

    it "accepts a path on a read-only mount of a writable filesystem" do
      assert(read_only?("42 1 0:2 / /profiles ro,relatime master:1 - ext4 /dev/vdb rw"))
    end

    it "accepts a path whose mount has a name the locale cannot read" do
      assert(read_only?("42 1 0:2 / /prófils ro - ext4 /dev/vdb rw".dup.force_encoding(Encoding::US_ASCII)))
    end

    it "accepts a path on a read-only filesystem" do
      assert(read_only?("42 1 0:2 / /profiles rw,relatime - squashfs /dev/loop0 ro,errors=continue"))
    end

    it "asks the system by default" do
      Dir.mktmpdir { |dir| refute(Lyre::Config::Mounts.read_only?(dir)) }
    end

    it "refuses a path that does not exist" do
      Dir.mktmpdir { |dir| refute(Lyre::Config::Mounts.read_only?(File.join(dir, "missing"))) }
    end

    it "refuses every path on a system without /proc" do
      refute(Lyre::Config::Mounts.read_only?(__FILE__, read: -> (path) { raise Errno::ENOENT, path }))
    end
  end
end
