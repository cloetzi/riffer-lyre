# frozen_string_literal: true

module Lyre::Config::Mounts
  extend self

  def read_only?(path, read: -> (file) { File.read(file) })
    File.open(path, File::RDONLY | File::NONBLOCK) do |file|
      mount_id = read.call("/proc/self/fdinfo/#{file.fileno}")[/^mnt_id:\s*(\d+)$/, 1]
      mount = read.call("/proc/self/mountinfo").b.lines.map(&:split).find { |fields| fields.first == mount_id }
      !mount.nil? && read_only_mount?(mount)
    end

  rescue Errno::ENOENT, Errno::ENOTDIR, Errno::ELOOP, Errno::EACCES, Errno::ENXIO
    false
  end

  private

  def read_only_mount?(fields)
    mount_options = fields.fetch(5)
    filesystem_options = fields.fetch(-1)
    [mount_options, filesystem_options].any? { |options| options.split(",").include?("ro") }
  end
end
