# frozen_string_literal: true

class Lyre::SentFiles
  FOLDER = "received"

  def self.path(name) = "#{FOLDER}/#{name}"

  def initialize(episodes, media)
    @episodes = episodes
    @media = media
    # @type var named: Hash[String, String]
    named = {}
    @named = named
  end

  def name(filename, sha256)
    taken = {**@named, **@episodes.files.transform_values(&:to_s)}
    number = 1
    number += 1 until [nil, sha256].include?(taken[Lyre::FileName.numbered(filename, number)])
    name = Lyre::FileName.numbered(filename, number)
    @named[name] = sha256
    name
  end

  def paths = kept.keys

  def read(path) = @media.read(kept.fetch(path))

  private

  def kept
    @episodes.files.to_h { |name, sha256| [self.class.path(name), sha256] }.compact
  end
end
