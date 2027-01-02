# frozen_string_literal: true

require "tmpdir"

module Lyre::CLI::Backup
  extend self

  STATE = "state"
  PROFILE = "profile"
  LEFT_OUT = [
    Lyre::State::Folder::LOCK,
    Lyre::State::WriteLock::FILE,
    Lyre::State::Filling::LOST_AND_FOUND,
    "before-*",
    "runtime/matrix",
    "runtime/media"
  ].freeze

  def call(profile, state_dir, out:, err:, env:)
    raise Lyre::Invalid, ["the backup would go to the terminal; send it to a file"] if out.tty?

    written = Lyre::Config.read(profile)
    key = Lyre::Config.backup_key(written.settings, env)
    Lyre::State.open_beside(state_dir, profile:) do |beside|
      Dir.mktmpdir("lyre-backup") do |copy|
        copy_state(beside, state_dir, File.join(copy, STATE))
        copy_profile(profile, copy)
        out.binmode
        sealed = Lyre::Backup::Start.write(out, key, state: Lyre::State.version, fingerprint: written.fingerprint)
        Lyre::Backup::Archive.write(copy, sealed)
        sealed.finish
        out.flush
      end
    end

    0
  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue SystemCallError => e
    err.puts("the backup failed: #{e.message}")
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  private

  def copy_state(beside, state_dir, to)
    known = copy_folder(state_dir, to, known: {}, except: LEFT_OUT)
    beside.hold_writes { |path| copy_folder(path, to, known:, except: LEFT_OUT) }
  end

  def copy_profile(profile, copy)
    copy_until_same(profile.path, File.join(copy, PROFILE))
    copy_until_same(profile.shared_dir, File.join(copy, Lyre::Profile::SHARED))
  end

  def copy_until_same(from, to, known: {})
    found = copy_folder(from, to, known:)
    copy_until_same(from, to, known: found) unless found == known
  end

  def copy_folder(from, to, known:, except: [])
    Lyre::Backup::FolderCopy.call(from, to, Lyre::Backup::FolderCopy.files(from, except:), known:)
  end
end
