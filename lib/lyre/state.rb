# frozen_string_literal: true

class Lyre::State
  class Invalid < StandardError
  end

  def self.open(dir, profile_dir:)
    path = File.realdirpath(dir)
    refusal = Lyre::State::Folder.refusal(path, profile_dir:)
    raise Invalid, "#{dir}: #{refusal}" if refusal

    new(path)
  rescue SystemCallError => e
    raise Invalid, "#{dir}: cannot be the state folder: #{e.message}"
  end

  # @dynamic sessions
  attr_reader :sessions

  def initialize(path)
    folders = ["", "runtime", "runtime/sessions"].map { |name| Lyre::State::Folder.create(File.join(path, name)) }
    @sessions = Lyre::State::Sessions.new(folders.fetch(-1))
    freeze
  end
end
