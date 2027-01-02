# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "stringio"
require "support/conversation_folder"
require "support/profile_folder"
require "support/scripted_provider"
require "support/sealed_backup"
require "tmpdir"

describe Lyre::CLI::Restore do
  let(:folder) { ProfileFolder.new }
  let(:profile) { Lyre::Profile.new(folder.path) }
  let(:root) { Dir.mktmpdir }
  let(:state_dir) { File.join(root, "state") }
  let(:new_dir) { File.join(root, "new") }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  before { write_settings("mock/model") }

  after do
    ScriptedProvider.unregister
    folder.remove
    FileUtils.remove_entry(root)
  end

  def write_settings(model) = folder.write_settings("model" => model, "backup" => {"key" => ["BACKUP_KEY"]})

  def env = {"BACKUP_KEY" => SealedBackup::SECRET, **ScriptedProvider::ENVIRONMENT}

  def backup
    file = StringIO.new("".b)
    Lyre::CLI::Backup.call(profile, state_dir, out: file, err:, env:)
    file.string
  end

  def restore(bytes, env: self.env())
    Lyre::CLI::Restore.call(profile, new_dir, input: StringIO.new(bytes), out:, err:, env:)
  end

  def refused(bytes, **) = [restore(bytes, **), out.string, err.string, File.exist?(File.join(new_dir, "runtime"))]

  def chat(dir, line)
    Lyre::CLI::Chat.call(profile, dir, dev: true, input: StringIO.new(line), out: StringIO.new, err:, env:)
  end

  def use(dir = state_dir, &) = Lyre::State.open(dir, profile:, &)

  def next_steps
    "Never start the old Lyre again: both would answer the same messages.\n" \
      "If the profile has a Matrix channel, sign in first: lyre login --state #{new_dir} #{folder.path}\n"
  end

  describe ".call" do
    it "refuses to read from a terminal" do
      input = StringIO.new
      input.define_singleton_method(:tty?) { true }
      status = Lyre::CLI::Restore.call(profile, new_dir, input:, out:, err:, env:)

      assert_equal([1, "the backup comes from the standard input; add \"< FILE\"\n"], [status, err.string])
    end

    it "refuses a backup of a newer Lyre" do
      use(&:itself)
      bytes = backup.sub("\"state\":#{Lyre::State.version}", "\"state\":99")

      assert_equal(
        [
          1,
          "",
          "the backup cannot be restored: a newer Lyre wrote it (version 99, this Lyre knows #{Lyre::State.version})\n",
          false
        ],
        refused(bytes)
      )
    end

    it "refuses another key" do
      use(&:itself)

      assert_equal(
        [1, "", "the backup cannot be restored: the key is not the one it was made with\n", false],
        refused(backup, env: {"BACKUP_KEY" => "other"})
      )
    end

    it "refuses a damaged file, and leaves the folder empty" do
      use(&:itself)
      bytes = backup

      assert_equal(
        [[1, "", "the backup cannot be restored: it was changed or cut off\n", false], ["lock"]],
        [refused(bytes[...-1]), Dir.children(new_dir)]
      )
    end

    it "says why it failed" do
      use(&:itself)
      out.define_singleton_method(:puts) { |*_lines| raise Errno::EPIPE }

      assert_equal([1, "the restore failed: Broken pipe\n"], [restore(backup), err.string])
    end

    it "returns 130 on Ctrl-C" do
      input = StringIO.new
      input.define_singleton_method(:gets) { |*_arguments| raise Interrupt }

      assert_equal(130, Lyre::CLI::Restore.call(profile, new_dir, input:, out:, err:, env:))
    end

    it "goes on with the conversation, and with what Lyre learned" do
      write_settings("scripted/model")
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      chat(state_dir, "First")
      files = {
        Lyre::State::Learned::USER => "Likes tea",
        Lyre::State::Learned.note("a") => "We met",
        Lyre::State::Learned.skill("tea") => "Boil water"
      }
      use { |state| learn(state, files) }
      status = restore(backup)
      chat(new_dir, "Second")
      learned = use(new_dir) { |state| files.keys.to_h { |file| [file, learned(state).entries(file).first] } }
      texts = ConversationFolder.texts(provider.calls.last.fetch(:messages))

      assert_equal(
        [0, "Restored the state folder of Lyre #{Lyre::VERSION}.\n#{next_steps}", files, %w[First One. Second]],
        [status, out.string, learned, texts.last(3)]
      )
    end

    it "goes on without the photos of the open episode, which a backup leaves out" do
      write_settings("scripted/model")
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      chat(state_dir, "First")
      photo = {role: "user", content: "[photo]", source: "owner", attachments: [{kind: "photo", sha256: "abc"}]}
      use do |state|
        entry = Riffer::Rig::Stores::MessageEntry.new(message: photo, recorded_at: Time.now.iso8601)
        state.sessions.append(state.sessions.latest_episode("terminal").id, entry)
        File.write(File.join(state.channel_folder("media"), "abc"), "photo")
      end

      restore(backup)
      answer = chat(new_dir, "Second")
      files = use(new_dir) { |state| Dir.children(state.channel_folder("media")) }

      assert_equal([0, []], [answer, files])
    end

    it "forgets the messages that were waiting" do
      use do |state|
        message = Lyre::Channel::Message.new(
          channel: "matrix",
          room: "a",
          sender: "b",
          text: "c",
          id: "d",
          sent_at: Time.at(0),
          reply_to: nil,
          attachments: []
        )
        state.journal("matrix").receive(message)
        state.journal("matrix").move_to("position")
      end

      restore(backup)
      journal = use(new_dir) { |state| state.journal("matrix") }

      assert_equal([[], nil], [journal.entries, journal.position])
    end

    it "names what changed in the profile, keeps the old files and leaves the profile alone" do
      use(&:itself)
      bytes = backup
      folder.write("AGENTS.md", "Be terse.")
      folder.write("../_shared/settings.json", "{}")
      restore(bytes)
      kept = File.join(new_dir, "before-restore")

      assert_equal(
        [
          <<~TEXT,
            Restored the state folder of Lyre #{Lyre::VERSION}.
            The profile is not the one that Lyre had at the time of the backup. These files differ:
              example/AGENTS.md
              _shared/settings.json
            The old files are in #{kept}. Delete that folder when you don't need them.
            #{next_steps.chomp}
          TEXT
                  "Be kind.",
          "Be terse."
        ],
        [out.string, File.read(File.join(kept, "profile/AGENTS.md")), File.read(File.join(folder.path, "AGENTS.md"))]
      )
    end

    def learned(state) = state.learned(clock: -> { Time.at(0) })

    def learn(state, files)
      files.each do |file, text|
        edit = Lyre::State::Learned::Edit.new(file:, before: nil, after: text)
        learned(state).change([edit], source: "model", episode: nil, max_chars: 1000)
      end
    end
  end
end
