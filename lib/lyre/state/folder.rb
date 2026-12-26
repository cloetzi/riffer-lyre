# frozen_string_literal: true

require "fileutils"

module Lyre::State::Folder
  extend self

  PRIVATE = 0o700
  PRIVATE_FILE = 0o600
  OTHERS = 0o077
  LOCK = "lock"

  def refusal(path, profile:, stat: -> (existing) { File.stat(existing) })
    if profile && inside_settings?(path, profile)
      return "the state folder cannot be inside the profile or #{Lyre::Profile::SHARED}, " \
        "because Lyre may not write to them"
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

  def replace_file(path, content)
    unfinished = "#{path}.new"
    File.open(unfinished, "wb", PRIVATE_FILE) do |file|
      file.write(content)
      file.fsync
    end

    File.rename(unfinished, path)
  end

  def lock(path)
    file = File.new(File.join(path, LOCK), File::RDWR | File::CREAT, PRIVATE_FILE)
    return file if file.flock(File::LOCK_EX | File::LOCK_NB)

    file.close
    nil
  end

  private

  def inside_settings?(path, profile)
    [profile.path, profile.shared_dir].any? do |settings_dir|
      "#{path}/".start_with?("#{File.realdirpath(settings_dir)}/")
    end
  end
end
