# frozen_string_literal: true

require "fileutils"

module Lyre::State::Filling
  extend self

  UNFINISHED = ".restoring"
  LOST_AND_FOUND = "lost+found"
  EMPTY = [Lyre::State::Folder::LOCK, LOST_AND_FOUND].freeze

  def unfinished(path)
    return unless Dir.exist?(File.join(path, UNFINISHED))

    "a restore into it did not finish; delete everything in it and restore again"
  end

  def refusal(path)
    "it is not empty, and a restore never replaces anything" if (Dir.children(path) - EMPTY).any?
  end

  def call(path)
    # @type var complete: bool
    complete = false
    inside = Lyre::State::Folder.create(File.join(path, UNFINISHED))
    yield(inside)
    complete = true
    Dir.children(inside).each { |name| File.rename(File.join(inside, name), File.join(path, name)) }
    Dir.rmdir(inside)
  ensure
    FileUtils.rm_rf(File.join(path, UNFINISHED)) unless complete
  end
end
