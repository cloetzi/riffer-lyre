# frozen_string_literal: true

require "fileutils"

module Lyre::Backup::FolderCopy
  extend self

  Identity = Data.define(:inode, :size, :changed_at)

  def call(from, to, names, known: {})
    found = names.filter_map { |name| copy(File.join(from, name), File.join(to, name), name, known) }.to_h
    (known.keys - found.keys).each { |name| FileUtils.rm_f(File.join(to, name)) }
    found
  end

  def files(folder, except: []) = files_in(folder, "", except, [])

  private

  def files_in(folder, inside, except, above)
    here = File.join(folder, inside)
    real = File.realpath(here)
    return [] if above.include?(real)

    Dir.children(here).sort.flat_map do |child|
      name = inside.empty? ? child : File.join(inside, child)
      path = File.join(folder, name)
      next [] if except.any? { |pattern| File.fnmatch?(pattern, name, File::FNM_PATHNAME | File::FNM_DOTMATCH) }
      next [name] if File.file?(path)

      File.directory?(path) ? files_in(folder, name, except, [*above, real]) : []
    end

  rescue Errno::ENOENT
    []
  end

  def copy(from, to, name, known)
    stat = File.stat(from)
    identity = Identity.new(inode: stat.ino, size: stat.size, changed_at: stat.mtime)
    unless known[name] == identity
      FileUtils.mkdir_p(File.dirname(to))
      IO.copy_stream(from, to)
    end

    [name, identity]
  rescue Errno::ENOENT
    nil
  end
end
