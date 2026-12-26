# frozen_string_literal: true

class Lyre::State
  MIGRATIONS = [
    {
      "runtime/sessions/*.jsonl" => -> (lines) { Lyre::State::Origins.add_to_session(lines) },
      "runtime/journals/*.jsonl" => -> (lines) { Lyre::State::Origins.add_to_journal(lines) }
    },
    {
      "runtime/sessions/*.jsonl" => lambda { |lines|
        lines.map { |line| line.fetch(:type) == "episode" ? {**line, fingerprint: nil} : line }
      }
    }
  ].freeze

  def self.open(dir, profile:, migrations: MIGRATIONS)
    state, lock = claim(dir, profile, migrations)
    begin
      yield(state)
    ensure
      lock.close
    end
  end

  def self.claim(dir, profile, migrations)
    path = File.realdirpath(dir)
    refusal = Lyre::State::Folder.refusal(path, profile:)
    raise Lyre::Invalid, ["#{dir}: #{refusal}"] if refusal

    lock = Lyre::State::Folder.lock(Lyre::State::Folder.create(path))
    raise Lyre::Invalid, ["#{dir}: another Lyre is using the state folder"] unless lock

    problem = Lyre::State::Upgrade.call(path, migrations)
    if problem
      lock.close
      raise Lyre::Invalid, ["#{dir}: #{problem}"]
    end

    [new(path), lock]
  rescue SystemCallError => e
    raise Lyre::Invalid, ["#{dir}: cannot be the state folder: #{e.message}"]
  end

  private_class_method :new, :claim

  # @dynamic sessions
  attr_reader :sessions

  def initialize(path)
    @runtime = Lyre::State::Folder.create(File.join(path, "runtime"))
    @sessions = Lyre::State::Sessions.new(runtime_folder("sessions"))
    freeze
  end

  def channel_folder(name) = runtime_folder(name)

  def episodes(conversation, settings:, fingerprint:, clock:)
    Lyre::State::Episodes.new(conversation, sessions: @sessions, settings:, fingerprint:, clock:)
  end

  def journal(channel) = Lyre::State::Journal.new(File.join(runtime_folder("journals"), "#{channel}.jsonl"))

  private

  def runtime_folder(name) = Lyre::State::Folder.create(File.join(@runtime, name))
end
