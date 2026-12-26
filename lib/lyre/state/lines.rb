# frozen_string_literal: true

require "json"

module Lyre::State::Lines
  extend self

  PRIVATE = 0o600

  def append(path, value, create:)
    line = "#{JSON.generate(value)}\n"
    File.open(path, File::RDWR | File::APPEND | (create ? File::CREAT : 0), PRIVATE) do |file|
      file.chmod(PRIVATE)
      file.write(broken_end?(file) ? "\n#{line}" : line)
      file.fsync
    end
  end

  def replace(path, values)
    Lyre::State::Folder.replace_file(path, values.map { |value| "#{JSON.generate(value)}\n" }.join)
  end

  def read(path)
    File.foreach(path, encoding: Encoding::UTF_8).lazy.filter_map { |line| parse(line) }
  end

  private

  def broken_end?(file)
    file.size.positive? && file.pread(1, file.size - 1) != "\n"
  end

  def parse(line)
    JSON.parse(line, symbolize_names: true)
  rescue JSON::ParserError
    nil
  end
end
