# frozen_string_literal: true

module Lyre::Config::ReadOnly
  extend self

  def first_writable(profile_dir, writable: -> (path) { File.writable?(path) })
    shared_dir = File.join(File.dirname(profile_dir), "_shared")
    first_writable_under([profile_dir, shared_dir], writable, [])
  end

  def problem(path)
    "#{path}: Lyre can write to this, so it could change its own settings; " \
      "mount the profile and _shared read-only, or pass --dev while developing"
  end

  private

  def first_writable_under(paths, writable, parents)
    paths.lazy.filter_map { |path| writable.call(path) ? path : first_writable_inside(path, writable, parents) }.first
  end

  def first_writable_inside(path, writable, parents)
    return unless File.directory?(path)

    folder = File.realpath(path)
    return if parents.include?(folder)

    children = Dir.children(path).sort.map { |name| File.join(path, name) }
    first_writable_under(children, writable, [*parents, folder])
  end
end
