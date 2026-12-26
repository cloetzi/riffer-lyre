# frozen_string_literal: true

require "fileutils"

class Lyre::State::Learned::Files
  LOG = "log.jsonl"
  KNOWN = ".known"
  UNFINISHED = ".unfinished"

  def initialize(dir)
    @dir = dir
    freeze
  end

  def names = Dir.glob("**/*.md", base: @dir)

  def read(file) = content_of(File.join(@dir, file))

  def known(file) = content_of(known_path(file))

  def changes
    path = File.join(@dir, LOG)
    File.exist?(path) ? Lyre::State::Lines.read(path).map { |line| load(line) }.to_a : []
  end

  def save(contents, change)
    files = contents.map { |file, content| {file:, content:} }
    Lyre::State::Folder.create(@dir)
    Lyre::State::Lines.replace(unfinished, [{files:, change: dump(change)}])
    finish
  end

  def finish
    return unless File.exist?(unfinished)

    Lyre::State::Lines.read(unfinished).each do |saved|
      saved.fetch(:files).each { |entry| replace(entry.fetch(:file), entry.fetch(:content)) }
      log(saved.fetch(:change))
    end

    File.delete(unfinished)
  end

  private

  def log(change)
    return if change.fetch(:edits).empty? || changes.last&.id == change.fetch(:id)

    Lyre::State::Lines.append(File.join(@dir, LOG), change, create: true)
  end

  def unfinished = File.join(@dir, UNFINISHED)

  def known_path(file) = File.join(@dir, KNOWN, file)

  def content_of(path) = File.exist?(path) ? File.read(path, encoding: Encoding::UTF_8).scrub : ""

  def replace(file, content)
    write(File.join(@dir, file), content) if read(file) == known(file)
    write(known_path(file), content)
  end

  def write(path, content)
    folder = File.dirname(path)
    if content.empty?
      FileUtils.rm_f(path)
      Dir.rmdir(folder) if Dir.empty?(folder)
    else
      Lyre::State::Folder.create(folder)
      Lyre::State::Folder.replace_file(path, content)
    end
  end

  def dump(change) = {**change.to_h, edits: change.edits.map(&:to_h)}

  def load(line)
    edits = line.fetch(:edits).map do |edit|
      Lyre::State::Learned::Edit.new(
        file: edit.fetch(:file),
        before: edit.fetch(:before),
        after: edit.fetch(:after)
      )
    end

    Lyre::State::Learned::Change.new(
      id: line.fetch(:id),
      at: line.fetch(:at),
      source: line.fetch(:source),
      episode: line.fetch(:episode),
      undoes: line.fetch(:undoes),
      edits:
    )
  end
end
