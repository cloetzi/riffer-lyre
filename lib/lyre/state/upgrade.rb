# frozen_string_literal: true

require "fileutils"

module Lyre::State::Upgrade
  extend self

  FIRST = 1
  FILE = "version"
  UNFINISHED = ".unfinished"
  INVALID = "the file #{FILE} in it does not hold a version number".freeze
  OLDER = "an older Lyre wrote it; start this Lyre with it once"
  NUMBER = /\A[1-9]\d*\n?\z/

  def call(dir, migrations)
    current = FIRST + migrations.size
    found = version_of(dir, current)
    return INVALID unless found
    problem = newer(found, current)
    return problem if problem

    migrate(dir, found, migrations.drop(found - FIRST)) if found < current
    Lyre::State::Folder.replace_file(File.join(dir, FILE), "#{current}\n")
    keep_copies(dir)
    nil
  end

  def outdated(dir, migrations)
    return "no Lyre has used it yet" unless used?(dir)

    current = FIRST + migrations.size
    found = version_of(dir, current)
    return INVALID unless found

    newer(found, current) || (OLDER if found < current)
  end

  def newer(found, current)
    "a newer Lyre wrote it (version #{found}, this Lyre knows #{current})" if found > current
  end

  private

  def used?(dir) = Dir.exist?(File.join(dir, "runtime"))

  def version_of(dir, current)
    path = File.join(dir, FILE)
    unless File.exist?(path)
      return used?(dir) ? FIRST : current
    end

    text = File.binread(path)
    text.to_i if text.match?(NUMBER)
  end

  def migrate(dir, found, migrations)
    copy = Lyre::State::Folder.create(File.join(dir, "before-#{found}#{UNFINISHED}"))
    names = migrations.flat_map(&:keys).uniq.flat_map { |files| Dir.glob(files, base: dir) }.uniq
    copy_missing(names, dir, copy)
    names.each { |name| change_file(name, copy, dir, migrations) }
  end

  def keep_copies(dir)
    Dir.glob("before-*#{UNFINISHED}", base: dir).each do |name|
      copy = File.join(dir, name)
      kept = copy.delete_suffix(UNFINISHED)
      FileUtils.rm_rf(kept)
      File.rename(copy, kept)
    end
  end

  def copy_missing(names, dir, copy)
    names.reject { |name| File.exist?(File.join(copy, name)) }.each do |name|
      Lyre::State::Folder.create(File.join(copy, File.dirname(name)))
      Lyre::State::Folder.replace_file(File.join(copy, name), File.binread(File.join(dir, name)))
    end
  end

  def change_file(name, copy, dir, migrations)
    changes = migrations.flat_map { |migration|
      migration.select { |files, _change| File.fnmatch?(files, name, File::FNM_PATHNAME) }.values
    }
    before = Lyre::State::Lines.read(File.join(copy, name)).to_a
    changed = changes.reduce(before) { |lines, change| change.call(lines) }
    Lyre::State::Lines.replace(File.join(dir, name), changed)
  end
end
