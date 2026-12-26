# frozen_string_literal: true

require "fileutils"
require "tmpdir"

class LearnedFolder
  attr_reader :learned, :writes

  def initialize
    @dir = Dir.mktmpdir
    @writes = Lyre::State::WriteLock.new(@dir)
    @learned = Lyre::State::Learned.new(File.join(@dir, "learned"), @writes, clock: -> { Time.at(0) })
  end

  def add(file, text)
    edit = Lyre::State::Learned::Edit.new(file:, before: nil, after: text)
    @learned.change([edit], source: "model", episode: "a", max_chars: 10_000)
  end

  def sessions
    Lyre::State::Sessions.new(FileUtils.mkdir_p(File.join(@dir, "sessions")).first, @writes)
  end

  def remove = FileUtils.remove_entry(@dir)
end
