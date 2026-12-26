# frozen_string_literal: true

module Lyre::Config::ReadOnly
  extend self

  def first_writable(profile, writable: -> (path) { !Lyre::Config::Mounts.read_only?(path) })
    first_writable_under([profile.path], writable, []) || first_writable_shared(profile.shared_dir, writable)
  end

  def problem(path)
    "#{path}: cannot confirm that this is on a read-only mount, so Lyre might be able to change its own settings; " \
      "on Linux, mount the folder that holds the profile and #{Lyre::Profile::SHARED} read-only, " \
      "or pass --dev while developing"
  end

  private

  def first_writable_shared(shared_dir, writable)
    return first_writable_under([shared_dir], writable, []) if File.exist?(shared_dir) || File.symlink?(shared_dir)

    profiles_dir = File.dirname(shared_dir)
    profiles_dir if writable.call(profiles_dir)
  end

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
