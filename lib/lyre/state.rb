# frozen_string_literal: true

class Lyre::State
  def self.open(dir, profile:)
    path = File.realdirpath(dir)
    refusal = Lyre::State::Folder.refusal(path, profile:)
    raise Lyre::Invalid, ["#{dir}: #{refusal}"] if refusal

    block_given? ? yield(new(path)) : new(path)
  rescue SystemCallError => e
    raise Lyre::Invalid, ["#{dir}: cannot be the state folder: #{e.message}"]
  end

  # @dynamic sessions
  attr_reader :sessions

  def initialize(path)
    folders = ["", "runtime", "runtime/sessions"].map { |name| Lyre::State::Folder.create(File.join(path, name)) }
    @sessions = Lyre::State::Sessions.new(folders.fetch(-1))
    freeze
  end
end
