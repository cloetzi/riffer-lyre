# frozen_string_literal: true

require "json"

class Lyre::State::Sessions
  class Unwritable < StandardError
  end

  PRIVATE = 0o600

  def initialize(dir)
    @dir = dir
  end

  def append(id, entry)
    line = line_of(id, entry)
    creation = entry.is_a?(Riffer::Rig::Stores::Header) ? File::CREAT : 0
    File.open(path_of(id), File::RDWR | File::APPEND | creation, PRIVATE) do |file|
      file.chmod(PRIVATE)
      file.write(broken_end?(file) ? "\n#{line}" : line)
      file.fsync
    end
  end

  def read(id)
    path = path_of(id)
    File.exist?(path) ? entries(path).to_a : []
  end

  def list(cwd: nil)
    headers = paths.filter_map { |path| header_of(path) }
    cwd ? headers.select { |header| header.cwd == cwd } : headers
  end

  def latest_episode(conversation)
    episodes = paths
      .filter_map { |path| episode_of(path) }
      .select { |episode| episode.conversation == conversation }
    followed = episodes.map(&:previous)
    episodes.reject { |episode| followed.include?(episode.id) }.last
  end

  def delete(id)
    File.delete(path_of(id))
  rescue Errno::ENOENT
    nil
  end

  private

  def paths = Dir.children(@dir).sort.map { |name| File.join(@dir, name) }

  def path_of(id)
    File.join(@dir, "#{id}.jsonl")
  end

  def line_of(id, entry)
    "#{JSON.generate(Lyre::State::Entries.dump(entry))}\n"
  rescue JSON::GeneratorError
    raise Unwritable, "session #{id}: a message has text that is not valid UTF-8", cause: nil
  end

  def broken_end?(file)
    file.size.positive? && file.pread(1, file.size - 1) != "\n"
  end

  def entries(path)
    updated = File.mtime(path)
    File.foreach(path, encoding: Encoding::UTF_8).lazy.filter_map { |line| entry_of(line, updated) }
  end

  def entry_of(line, updated)
    Lyre::State::Entries.load(JSON.parse(line, symbolize_names: true), updated:)
  rescue JSON::ParserError
    nil
  end

  def episode_of(path)
    entry = entries(path).first(2).last
    entry if entry.is_a?(Lyre::State::Episode)
  end

  def header_of(path)
    first = entries(path).first
    first if first.is_a?(Riffer::Rig::Stores::Header)
  end
end
