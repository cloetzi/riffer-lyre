# frozen_string_literal: true

require "fileutils"
require "find"

class Sandbox::Folders
  NAME = /\A[A-Za-z0-9_-]{1,100}\z/
  OUTSIDE = "The path must stay inside the workspace and must not go through a link."
  FULL = "The disk of the sandbox is full."
  NO_FILE = "There is no such file."
  TOO_LARGE = "The file is larger than #{Sandbox::LARGEST_FILE} bytes.".freeze

  def self.delete(path)
    Find.find(path) { |found| File.chmod(0o700, found) if File.lstat(found).directory? }
    FileUtils.remove_entry(path)
  end

  def initialize(root, write: -> (path, bytes) { File.binwrite(path, bytes) })
    @root = File.realpath(root)
    @write = write
  end

  def path(workspace) = File.join(@root, workspace)

  def exist?(workspace)
    path = path(workspace)
    File.directory?(path) && !File.symlink?(path)
  end

  def make(workspace)
    remove(workspace)
    Dir.mkdir(path(workspace), 0o700)
  end

  def store(workspace, name, bytes)
    return OUTSIDE unless inside?(workspace, name)

    path = File.join(path(workspace), name)
    FileUtils.mkdir_p(File.dirname(path))
    @write.call(path, bytes)
    nil
  rescue Errno::ENOSPC
    FileUtils.rm_f(path.to_s)
    FULL
  end

  def read(workspace, name)
    return ["", OUTSIDE] unless inside?(workspace, name)

    path = File.join(path(workspace), name)
    return ["", NO_FILE] unless File.file?(path)
    return ["", TOO_LARGE] if File.size(path) > Sandbox::LARGEST_FILE

    [File.binread(path), nil]
  end

  def remove(workspace)
    path = path(workspace)
    self.class.delete(path) if File.symlink?(path) || File.exist?(path)
  end

  def clear
    Dir.each_child(@root) { |name| self.class.delete(File.join(@root, name)) }
  end

  private

  def inside?(workspace, name)
    parts = name.split("/", -1)
    return false if name.include?("\0") || parts.empty? || parts.intersect?(["", ".", ".."])

    parts
      .each_index
      .map { |index| File.join(path(workspace), *parts.take(index + 1)) }
      .prepend(path(workspace))
      .none? { |path| File.symlink?(path) }
  end
end
