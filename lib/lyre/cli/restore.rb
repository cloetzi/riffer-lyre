# frozen_string_literal: true

require "fileutils"

module Lyre::CLI::Restore
  extend self

  UNPACKED = "before-restore"
  FOLDERS = [Lyre::CLI::Backup::STATE, Lyre::CLI::Backup::PROFILE, Lyre::Profile::SHARED].freeze
  WAITING = "runtime/journals"

  def call(profile, state_dir, input:, out:, err:, env:)
    raise Lyre::Invalid, ["the backup comes from the standard input; add \"< FILE\""] if input.tty?

    written = Lyre::Config.read(profile)
    key = Lyre::Config.backup_key(written.settings, env)
    input.binmode
    start = Lyre::Backup::Start.read(input)
    newer = Lyre::State::Upgrade.newer(start.state, Lyre::State.version)
    raise Lyre::Backup::Unreadable, newer if newer

    differs = start.fingerprint != written.fingerprint
    content = start.open(input, key)
    Lyre::State.fill(state_dir, profile:) do |folder|
      unpack(content, folder)
      FileUtils.rm_rf(File.join(folder, UNPACKED)) unless differs
    end

    out.puts("Restored the state folder of Lyre #{start.lyre}.")
    out.puts(changed_profile(profile, File.join(state_dir, UNPACKED))) if differs
    out.puts(next_steps(profile, state_dir))
    0
  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue Lyre::Backup::Unreadable => e
    err.puts("the backup cannot be restored: #{e.message}")
    1
  rescue SystemCallError => e
    err.puts("the restore failed: #{e.message}")
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  private

  def unpack(content, folder)
    unpacked = File.join(folder, UNPACKED)
    Lyre::Backup::Archive.read(content, unpacked, allowed: FOLDERS)
    state = File.join(unpacked, Lyre::CLI::Backup::STATE)
    Dir.children(state).each { |name| File.rename(File.join(state, name), File.join(folder, name)) }
    Dir.rmdir(state)
    FileUtils.rm_rf(File.join(folder, WAITING))
  end

  def changed_profile(profile, unpacked)
    [
      "The profile is not the one that Lyre had at the time of the backup. These files differ:",
      *different(profile.name, File.join(unpacked, Lyre::CLI::Backup::PROFILE), profile.path),
      *different(Lyre::Profile::SHARED, File.join(unpacked, Lyre::Profile::SHARED), profile.shared_dir),
      "The old files are in #{unpacked}. Delete that folder when you don't need them."
    ]
  end

  def different(label, old, new)
    Lyre::Backup::Differences.between(old, new).map { |name| "  #{File.join(label, name)}" }
  end

  def next_steps(profile, state_dir)
    [
      "Never start the old Lyre again: both would answer the same messages.",
      "If the profile has a Matrix channel, sign in first: lyre login --state #{state_dir} #{profile.path}"
    ]
  end
end
