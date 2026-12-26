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
    Lyre::State::Folder.create(path)
    @runtime = Lyre::State::Folder.create(File.join(path, "runtime"))
    @sessions = Lyre::State::Sessions.new(runtime_folder("sessions"))
    freeze
  end

  def channel_folder(name) = runtime_folder(name)

  def journal(channel) = Lyre::State::Journal.new(File.join(runtime_folder("journals"), "#{channel}.jsonl"))

  private

  def runtime_folder(name) = Lyre::State::Folder.create(File.join(@runtime, name))
end
