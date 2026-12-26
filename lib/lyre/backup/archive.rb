# frozen_string_literal: true

require "fileutils"
require "json"

module Lyre::Backup::Archive
  extend self

  LONGEST_LINE = 65_536
  PIECE = 65_536
  OUTSIDE = ["", ".", ".."].freeze

  def write(folder, out)
    Lyre::Backup::FolderCopy.files(folder).each do |name|
      File.open(File.join(folder, name), "rb") do |file|
        out.write("#{JSON.generate({type: "file", path: name, size: file.size})}\n")
        IO.copy_stream(file, out)
      end
    end
  end

  def read(input, folder, allowed:)
    until input.finished?
      entry = entry_in(input.line(LONGEST_LINE))
      name = entry.fetch("path")
      raise Lyre::Backup::Unreadable, "it holds something other than files" unless entry.fetch("type") == "file"
      raise Lyre::Backup::Unreadable, "it holds a file for another place" unless inside?(name, allowed)

      path = File.join(folder, name)
      raise Lyre::Backup::Unreadable, "it holds the same file twice" if File.exist?(path)

      FileUtils.mkdir_p(File.dirname(path))
      File.open(path, "wb", Lyre::State::Folder::PRIVATE_FILE) { |file| copy(input, file, entry.fetch("size")) }
    end
  end

  private

  def entry_in(line)
    JSON.parse(line)
  rescue JSON::ParserError
    raise Lyre::Backup::Unreadable, "it holds a list of files that no Lyre wrote", cause: nil
  end

  def inside?(name, allowed)
    parts = name.split("/", -1)
    allowed.include?(parts.first) &&
      parts.size > 1 &&
      parts.none? { |part| OUTSIDE.include?(part) } &&
      !name.include?("\0")
  end

  def copy(input, file, size)
    (0...size).step(PIECE) { |done| file.write(input.read([PIECE, size - done].min)) }
    file.fsync
  end
end
