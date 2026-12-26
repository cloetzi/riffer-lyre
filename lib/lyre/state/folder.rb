# frozen_string_literal: true

require "fileutils"

module Lyre::State::Folder
  extend self

  PRIVATE = 0o700
  OTHERS = 0o077

  def refusal(path, profile_dir:, stat: -> (existing) { File.stat(existing) })
    if inside_settings?(path, File.absolute_path(profile_dir))
      return "the state folder cannot be inside the profile or _shared, because Lyre may not write to them"
    end

    return unless File.exist?(path)
    return "the state folder is not a folder" unless File.directory?(path)

    found = stat.call(path)
    return "the state folder belongs to another user" unless found.owned?

    "other users can open the state folder; run chmod 700 on it" if found.mode.anybits?(OTHERS)
  end

  def create(path)
    FileUtils.mkdir_p(path, mode: PRIVATE)
    File.chmod(PRIVATE, path)
    path
  end

  private

  def inside_settings?(path, profile_dir)
    [profile_dir, File.join(File.dirname(profile_dir), "_shared")].any? do |settings_dir|
      "#{path}/".start_with?("#{File.realdirpath(settings_dir)}/")
    end
  end
end
