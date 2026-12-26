# frozen_string_literal: true

class Lyre::State
  def self.open(dir, profile:)
    state, lock = claim(dir, profile)
    begin
      yield(state)
    ensure
      lock.close
    end
  end

  def self.claim(dir, profile)
    path = File.realdirpath(dir)
    refusal = Lyre::State::Folder.refusal(path, profile:)
    raise Lyre::Invalid, ["#{dir}: #{refusal}"] if refusal

    state = new(path)
    lock = Lyre::State::Folder.lock(path)
    raise Lyre::Invalid, ["#{dir}: another Lyre is using the state folder"] unless lock

    [state, lock]
  rescue SystemCallError => e
    raise Lyre::Invalid, ["#{dir}: cannot be the state folder: #{e.message}"]
  end

  private_class_method :new, :claim

  # @dynamic sessions
  attr_reader :sessions

  def initialize(path)
    folders = ["", "runtime", "runtime/sessions"].map { |name| Lyre::State::Folder.create(File.join(path, name)) }
    @sessions = Lyre::State::Sessions.new(folders.fetch(-1))
    freeze
  end
end
