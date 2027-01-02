# frozen_string_literal: true

class Lyre::State
  # @type var only_new_entries: Lyre::State::Upgrade::migration
  only_new_entries = {}

  # @type var no_lines: Array[String]
  no_lines = []

  MIGRATIONS = [
    {
      "runtime/sessions/*.jsonl" => -> (lines) { Lyre::State::Origins.add_to_session(lines) },
      "runtime/journals/*.jsonl" => -> (lines) { Lyre::State::Origins.add_to_journal(lines) }
    },
    {
      "runtime/sessions/*.jsonl" => lambda { |lines|
        lines.map { |line| line.fetch(:type) == "episode" ? {**line, fingerprint: nil} : line }
      }
    },
    {"runtime/journals/*.jsonl" => -> (lines) { Lyre::State::TextIds.add(lines) }},
    {
      "runtime/journals/*.jsonl" => lambda { |lines|
        lines.map { |line| line.fetch(:type) == "received" ? {**line, reply_to: nil} : line }
      }
    },
    {
      "runtime/journals/*.jsonl" => lambda { |lines|
        lines.map do |line|
          line.fetch(:type) == "started" ? {**line.except(:prompt), prompts: [line.fetch(:prompt)]} : line
        end
      }
    },
    only_new_entries,
    {
      "runtime/sessions/*.jsonl" => lambda { |lines|
        lines.map { |line| line.fetch(:type) == "review" ? {**line, lines: no_lines} : line }
      }
    },
    only_new_entries,
    {"runtime/journals/*.jsonl" => -> (lines) { Lyre::State::NoAttachments.add(lines) }},
    only_new_entries,
    only_new_entries
  ].freeze

  def self.version = Upgrade::FIRST + MIGRATIONS.size

  def self.open(dir, profile:, migrations: MIGRATIONS)
    state, lock = claim(dir, profile, migrations)
    begin
      yield(state)
    ensure
      lock.close
    end
  end

  def self.open_beside(dir, profile:, migrations: MIGRATIONS)
    yield(beside(dir, profile, migrations))
  end

  def self.fill(dir, profile:, &)
    path, lock = claim_empty(dir, profile)
    begin
      Lyre::State::Filling.call(path, &)
    ensure
      lock.close
    end
  end

  def self.claim_empty(dir, profile)
    path = allowed_path(dir, profile)
    lock = lock(dir, path)
    problem = Lyre::State::Filling.refusal(path)
    return [path, lock] unless problem

    lock.close
    raise Lyre::Invalid, ["#{dir}: #{problem}"]
  rescue SystemCallError => e
    raise Lyre::Invalid, ["#{dir}: cannot be the state folder: #{e.message}"]
  end

  def self.claim(dir, profile, migrations)
    path = allowed_path(dir, profile)
    lock = lock(dir, path)
    writes = Lyre::State::WriteLock.new(path)
    problem = writes.share { Lyre::State::Upgrade.call(path, migrations) }
    if problem
      lock.close
      raise Lyre::Invalid, ["#{dir}: #{problem}"]
    end

    eraser = Lyre::State::Eraser.new(path, writes)
    eraser.finish
    [new(path, writes, eraser), lock]
  rescue SystemCallError => e
    raise Lyre::Invalid, ["#{dir}: cannot be the state folder: #{e.message}"]
  end

  def self.beside(dir, profile, migrations)
    path = allowed_path(dir, profile)
    problem = Lyre::State::Upgrade.outdated(path, migrations)
    raise Lyre::Invalid, ["#{dir}: #{problem}"] if problem

    Lyre::State::Beside.new(path, Lyre::State::WriteLock.new(path))
  rescue SystemCallError => e
    raise Lyre::Invalid, ["#{dir}: cannot be the state folder: #{e.message}"]
  end

  def self.lock(dir, path)
    lock = Lyre::State::Folder.lock(Lyre::State::Folder.create(path))
    lock || raise(Lyre::Invalid, ["#{dir}: another Lyre is using the state folder"])
  end

  def self.allowed_path(dir, profile)
    path = File.realdirpath(dir)
    refusal = Lyre::State::Folder.refusal(path, profile:) || Lyre::State::Filling.unfinished(path)
    raise Lyre::Invalid, ["#{dir}: #{refusal}"] if refusal

    path
  end

  def self.profile_skills_path(path) = File.join(path, "runtime", "profile_skills.jsonl")

  def self.sign_ins(path, writes)
    Lyre::State::SignIns.new(Lyre::State::Folder.create(File.join(path, "runtime", "mcp-tokens")), writes)
  end

  private_class_method :new, :claim, :claim_empty, :lock, :beside, :allowed_path

  # @dynamic sessions, eraser
  attr_reader :sessions, :eraser

  def initialize(path, writes, eraser)
    @path = path
    @writes = writes
    @eraser = eraser
    @runtime = Lyre::State::Folder.create(File.join(path, "runtime"))
    @sessions = Lyre::State::Sessions.new(runtime_folder("sessions"), writes)
    @media = Lyre::State::Media.new(runtime_folder("media"), writes)
    freeze
  end

  def channel_folder(name) = runtime_folder(name)

  def conversations(settings:, fingerprint:, clock:)
    Lyre::State::Conversations.new(@sessions, media: @media, settings:, fingerprint:, clock:)
  end

  def last_runs = Lyre::State::LastRuns.new(File.join(@path, Lyre::State::LastRuns::FILE), @writes)

  def approvals = Lyre::State::Approvals.new(File.join(@path, Lyre::State::Approvals::FILE), @writes)

  def keep_profile_skills(names)
    @writes.share { Lyre::State::Lines.replace(Lyre::State.profile_skills_path(@path), [{names:}]) }
  end

  def journal(channel)
    Lyre::State::Journal.new(File.join(runtime_folder("journals"), "#{channel}.jsonl"), @writes)
  end

  def sign_ins = Lyre::State.sign_ins(@path, @writes)

  def learned(clock:) = Lyre::State::Learned.new(File.join(@path, "learned"), @writes, clock:)

  private

  def runtime_folder(name) = Lyre::State::Folder.create(File.join(@runtime, name))
end
