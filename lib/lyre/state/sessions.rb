# frozen_string_literal: true

class Lyre::State::Sessions
  class Unwritable < StandardError
  end

  MARKS = [Lyre::State::Closing, Lyre::State::Review, Lyre::State::Offer].freeze

  def initialize(dir, writes)
    @dir = dir
    @writes = writes
  end

  def start(id, entries)
    lines = entries.map { |entry| Lyre::State::Entries.dump(entry) }
    @writes.share { Lyre::State::Lines.replace(path_of(id), lines) }
  end

  def append(id, entry)
    @writes.share do
      Lyre::State::Lines.append(
        path_of(id),
        Lyre::State::Entries.dump(entry),
        create: entry.is_a?(Riffer::Rig::Stores::Header)
      )
    end

  rescue JSON::GeneratorError
    raise Unwritable, "session #{id}: a message has text that is not valid UTF-8", cause: nil
  end

  def read(id)
    path = path_of(id)
    File.exist?(path) ? entries(path).to_a : []
  end

  def list(cwd: nil)
    headers = paths.filter_map { |path| header_of(path) }
    cwd ? headers.select { |header| header.cwd == cwd } : headers
  end

  def newest_first(except:)
    paths.reverse.lazy.reject { |path| path == path_of(except) }.map { |path| entries(path).to_a }
  end

  def latest_episode(conversation)
    episodes = paths
      .filter_map { |path| episode_of(path) }
      .select { |episode| episode.conversation == conversation }
    followed = episodes.map(&:previous)
    episodes.reject { |episode| followed.include?(episode.id) }.last
  end

  def conversations = paths.filter_map { |path| episode_of(path)&.conversation }.uniq

  def unreviewed_episodes
    marked = marked_episodes
    followed = marked.map { |episode, _marks| episode.previous }
    marked.flat_map do |episode, marks|
      closed = marks.any?(Lyre::State::Closing) || followed.include?(episode.id)
      closed && marks.none?(Lyre::State::Review) ? [episode] : []
    end
  end

  def untold_reviews(conversation)
    marked_episodes
      .select { |episode, _marks| episode.conversation == conversation }
      .filter_map do |episode, marks|
        review = marks.rfind { |mark| mark.is_a?(Lyre::State::Review) }
        [episode, review] if review.is_a?(Lyre::State::Review) && review.lines.any?
      end
      .to_h
  end

  def offers(conversation)
    marked_episodes
      .select { |episode, _marks| episode.conversation == conversation }
      .flat_map { |_episode, marks| marks.flat_map { |mark| mark.is_a?(Lyre::State::Offer) ? [mark] : [] } }
  end

  def delete(id)
    @writes.share { File.delete(path_of(id)) }
  rescue Errno::ENOENT
    nil
  end

  private

  def paths = Dir.glob("*.jsonl", base: @dir).sort.map { |name| File.join(@dir, name) }

  def path_of(id)
    File.join(@dir, "#{id}.jsonl")
  end

  def entries(path)
    updated = File.mtime(path)
    Lyre::State::Lines.read(path).map { |saved| Lyre::State::Entries.load(saved, updated:) }
  end

  def marked_episodes
    paths.filter_map do |path|
      episode = episode_of(path)
      next unless episode

      marks = entries(path).select { |entry| MARKS.include?(entry.class) }
      [episode, marks.to_a]
    end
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
