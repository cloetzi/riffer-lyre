# frozen_string_literal: true

require "test_helper"
require "json"
require "support/profile_folder"
require "support/sealed_backup"
require "support/session_header"
require "tmpdir"

describe Lyre::CLI::Backup do
  let(:folder) { ProfileFolder.new }
  let(:profile) { Lyre::Profile.new(folder.path) }
  let(:state_dir) { Dir.mktmpdir }
  let(:out) { StringIO.new("".b) }
  let(:err) { StringIO.new }

  before { write_settings }

  after do
    folder.remove
    FileUtils.remove_entry(state_dir)
  end

  def write_settings(settings = {"backup" => {"key" => ["BACKUP_KEY"]}})
    folder.write_settings("model" => "mock/model", **settings)
  end

  def backup(env: {"BACKUP_KEY" => "hunter2"}) = Lyre::CLI::Backup.call(profile, state_dir, out:, err:, env:)

  def open_state(&) = Lyre::State.open(state_dir, profile:, &)

  def save(state, id) = state.sessions.append(id, SessionHeader.build(id:))

  def refused(**) = [backup(**), out.string, err.string]

  def files_in_backup
    input = SealedBackup.open(out.string)
    files = {}
    until input.finished?
      entry = JSON.parse(input.line(10_000))
      files[entry.fetch("path")] = input.read(entry.fetch("size"))
    end

    files
  end

  describe ".call" do
    it "refuses to write to a terminal" do
      out.define_singleton_method(:tty?) { true }

      assert_equal([1, "", "the backup would go to the terminal; send it to a file\n"], refused)
    end

    it "refuses to run without a setting for the key" do
      write_settings({})

      assert_equal([1, "", "\"backup.key\" is not set, and a backup is always encrypted\n"], refused)
    end

    it "refuses to run without the key" do
      assert_equal([1, "", "setting \"backup\" is missing environment variables: BACKUP_KEY\n"], refused(env: {}))
    end

    it "refuses a folder that no Lyre has used" do
      assert_equal([1, "", "#{state_dir}: no Lyre has used it yet\n"], refused)
    end

    it "says why it failed" do
      open_state(&:itself)
      out.define_singleton_method(:write) { |*_texts| raise Errno::EPIPE }

      assert_equal([1, "the backup failed: Broken pipe\n"], [backup, err.string])
    end

    it "returns 130 on Ctrl-C" do
      open_state(&:itself)
      out.define_singleton_method(:write) { |*_texts| raise Interrupt }

      assert_equal(130, backup)
    end

    it "holds the state and the profile with its shared files, but no lock, photo, Matrix key or copy of a migration" do
      folder.write("../_shared/settings.json", "{}")
      open_state do |state|
        save(state, "a")
        File.write(File.join(state.channel_folder("matrix"), "keys"), "secret")
        File.write(File.join(state.channel_folder("media"), "photo"), "secret")
      end

      FileUtils.mkdir(File.join(state_dir, "before-1"))
      File.write(File.join(state_dir, "before-1/old"), "")

      assert_equal(
        [
          0,
          %w[
            _shared/settings.json
            profile/.riffer/settings.json
            profile/AGENTS.md
            state/runtime/sessions/a.jsonl
            state/version
          ]
        ],
        [backup, files_in_backup.keys]
      )
    end

    it "takes the key from a file, and shows no private text" do
      folder.write("key", "hunter2\n")
      open_state { |state| save(state, "private-name") }
      backup(env: {"BACKUP_KEY_FILE" => File.join(folder.path, "key")})
      start, sealed = out.string.split("\n", 2)

      assert_equal(
        [[Lyre::State.version, Lyre::Config.read(profile).fingerprint], false, true],
        [
          JSON.parse(start).values_at("state", "fingerprint"),
          out.string.match?(/private-name|Be kind|mock/),
          sealed.bytesize.positive?
        ]
      )
    end

    it "is whole while a running Lyre saves messages and learns" do
      stopping = false
      open_state do |state|
        learned = state.learned(clock: -> { Time.at(0) })
        save(state, "s0")
        learn(learned, "0")
        writers = [
          Thread.new { (1..).each { |number| stopping ? break : pause { save(state, "s#{number % 5}") } } },
          Thread.new { (1..).each { |number| stopping ? break : pause { learn(learned, number.to_s) } } }
        ]
        sleep(0.05)
        backup
        stopping = true
        writers.each(&:join)
      end

      files = files_in_backup
      lines = files.select { |name, _content| name.end_with?(".jsonl") }.values.flat_map(&:lines)
      log = files.fetch("state/learned/log.jsonl").lines.map { |line| JSON.parse(line).fetch("edits").first["after"] }

      assert_equal(
        [[], log],
        [
          lines.reject { |line|
            JSON.parse(line)
          },
          files.fetch("state/learned/memory/USER.md").split("\n\n").map(&:chomp)
        ]
      )
    end

    def pause
      yield
      sleep(0.002)
    end

    def learn(learned, text)
      edit = Lyre::State::Learned::Edit.new(file: "memory/USER.md", before: nil, after: text)
      learned.change([edit], source: "model", episode: nil, max_chars: 1_000_000)
    end
  end
end
