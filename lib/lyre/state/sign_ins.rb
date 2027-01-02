# frozen_string_literal: true

require "json"

class Lyre::State::SignIns
  def initialize(dir, writes)
    @dir = dir
    @writes = writes
    freeze
  end

  def read(name)
    path = path_of(name)
    File.exist?(path) ? JSON.parse(File.read(path, encoding: Encoding::UTF_8)) : {}
  end

  def change(name)
    @writes.share do
      before = read(name)
      after = yield(before)
      next if after == before || read(name) != before

      Lyre::State::Folder.replace_file(path_of(name), JSON.pretty_generate(after))
    end

    nil
  end

  private

  def path_of(name) = File.join(@dir, "#{name}.json")
end
