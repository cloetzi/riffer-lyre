# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/owner_prompt"
require "support/session_header"
require "tmpdir"

describe Lyre::State do
  let(:root) { File.realpath(Dir.mktmpdir) }
  let(:profile_dir) { FileUtils.mkdir_p(File.join(root, "profiles", "example")).first }
  let(:dir) { File.join(root, "state") }

  after { FileUtils.remove_entry(root) }

  describe ".open" do
    def open_state(path = dir, &use)
      use ||= :itself.to_proc
      Lyre::State.open(path, profile: Lyre::Profile.new(profile_dir), &use)
    end

    def problem(path)
      open_state(path)
      nil
    rescue Lyre::Invalid => e
      e.message
    end

    it "refuses a folder that may not hold the state, naming it" do
      path = File.join(profile_dir, "state")

      assert_raises_with_message(
        Lyre::Invalid,
        "#{path}: the state folder cannot be inside the profile or _shared, because Lyre may not write to them"
      ) { open_state(path) }
    end

    it "refuses a folder it cannot create" do
      path = File.join(root, "missing", "state")

      assert_match(/\A#{path}: cannot be the state folder: No such file or directory/, problem(path))
    end

    it "refuses a folder that is open already" do
      assert_raises_with_message(Lyre::Invalid, "#{dir}: another Lyre is using the state folder") do
        open_state { open_state }
      end
    end

    it "refuses a folder of a newer Lyre, and leaves it unlocked" do
      open_state
      File.write(File.join(dir, "version"), "99\n")

      2.times { assert_match(/\A#{dir}: a newer Lyre wrote it \(version 99,/, problem(dir)) }
    end

    it "changes no format while another command holds the folder" do
      open_state { |state| state.sessions.append("a", SessionHeader.build) }
      saved = File.join(dir, "runtime/sessions/a.jsonl")
      before = File.read(saved)
      migrations = [*Lyre::State::MIGRATIONS, {"runtime/sessions/*.jsonl" => -> (_lines) { [] }}]
      profile = Lyre::Profile.new(profile_dir)
      upgrade = nil
      during = Lyre::State.open_beside(dir, profile:) do |beside|
        beside.hold_writes do
          upgrade = Thread.new { Lyre::State.open(dir, profile:, migrations:) { File.read(saved) } }
          upgrade.join(0.05)
          File.read(saved)
        end
      end

      assert_equal([before, ""], [during, upgrade.value])
    end

    it "creates folders that only its own user can open, whatever the umask" do
      before = File.umask(0)
      begin
        open_state
      ensure
        File.umask(before)
      end

      modes = ["", "runtime", "runtime/sessions"].map { |name| File.stat(File.join(dir, name)).mode & 0o777 }

      assert_equal([0o700, 0o700, 0o700], modes)
    end

    it "creates a folder for a channel that only its own user can open" do
      folder = open_state { |state| state.channel_folder("matrix") }

      assert_equal(["#{File.realpath(dir)}/runtime/matrix", 0o700], [folder, File.stat(folder).mode & 0o777])
    end

    it "keeps what it learned, also for a command beside it" do
      profile = Lyre::Profile.new(profile_dir)
      clock = -> { Time.at(0) }
      edit = Lyre::State::Learned::Edit.new(file: "memory/USER.md", before: nil, after: "Likes tea")
      entries = open_state do |state|
        state.learned(clock:).change([edit], source: "model", episode: nil, max_chars: 100)
        Lyre::State.open_beside(dir, profile:) { |beside| beside.learned(clock:).entries("memory/USER.md") }
      end

      assert_equal(["Likes tea"], entries)
    end

    it "keeps the sessions of an earlier run" do
      open_state { |state| state.sessions.append("a", SessionHeader.build) }

      assert_equal(["a"], open_state { |state| state.sessions.list.map(&:id) })
    end

    it "brings a folder of milestone 1 up to date" do
      open_state { |state| state.sessions.append("a", SessionHeader.build) }
      File.delete(File.join(dir, "version"))
      retitle = {"runtime/sessions/*.jsonl" => -> (lines) { lines.map { |line| {**line, title: "new"} } }}
      titles = Lyre::State.open(dir, profile: Lyre::Profile.new(profile_dir), migrations: [retitle]) { |state|
        state.sessions.list.map(&:title)
      }

      assert_equal(["new"], titles)
    end

    it "gives the messages and the open prompts of milestone 1 their source, and its texts a room" do
      time = "2026-01-02T03:04:05.000Z"
      open_state do |state|
        state.sessions.append("a", SessionHeader.build)
        %w[owner model].each do |source|
          message = {role: source == "owner" ? "user" : "assistant", content: "Hi", source:}
          state.sessions.append("a", Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at: time))
        end
      end

      FileUtils.mkdir_p(File.join(dir, "runtime/journals"))
      File.write(
        File.join(dir, "runtime/journals/matrix.jsonl"),
        <<~LINES
          {"type":"received","id":"$1","channel":"matrix","room":"!home","sender":"@owner","text":"Hi","sent_at_ms":0}
          {"type":"started","id":"$1","prompt":"Hi"}
          {"type":"text","id":"$1","text":"Hello.","last":true}
        LINES
      )
      File.delete(File.join(dir, "version"))
      sources, prompt, texts = open_state { |state|
        messages = Lyre::State::Transcript.messages_in(state.sessions.read("a"))
        journal = state.journal("matrix")
        [messages.map { |entry| entry.message.fetch(:source) }, journal.entries.first.prompts, journal.texts]
      }

      assert_equal(
        [%w[owner model], [OwnerPrompt.build("Hi", ref: "$1")], [["$1-0", "!home", "Hello."]]],
        [sources, prompt, texts.map { |text| [text.id, text.room, text.text] }]
      )
    end

    it "gives the episodes of milestone 1 no profile" do
      File.write(
        File.join(FileUtils.mkdir_p(File.join(dir, "runtime/sessions"), mode: 0o700).fetch(0), "a.jsonl"),
        "{\"type\":\"episode\",\"id\":\"a\",\"conversation\":\"room\",\"previous\":null,\"recorded_at\":\"2026\"}\n"
      )
      File.chmod(0o700, dir)
      episode = open_state { |state| state.sessions.read("a").first }

      assert_equal(["room", nil], [episode.conversation, episode.fingerprint])
    end

    it "gives the reviews of version 4 no lines" do
      sessions = FileUtils.mkdir_p(File.join(dir, "runtime/sessions"), mode: 0o700).fetch(0)
      File.write(File.join(dir, "version"), "4\n")
      File.write(
        File.join(sessions, "a.jsonl"),
        "{\"type\":\"review\",\"outcome\":\"done\",\"recorded_at\":\"2026\"}\n"
      )
      File.chmod(0o700, dir)

      assert_empty(open_state { |state| state.sessions.read("a").first.lines })
    end

    it "gives the waiting messages of version 9 no attachments" do
      journals = FileUtils.mkdir_p(File.join(dir, "runtime/journals"), mode: 0o700).fetch(0)
      File.write(File.join(dir, "version"), "9\n")
      File.write(
        File.join(journals, "matrix.jsonl"),
        "{\"type\":\"received\",\"id\":\"$1\",\"channel\":\"matrix\",\"room\":\"!home\",\"sender\":\"@owner\"," \
          "\"text\":\"Hi\",\"reply_to\":null,\"sent_at_ms\":0}\n"
      )
      File.chmod(0o700, dir)

      assert_empty(open_state { |state| state.journal("matrix").entries.first.cause.attachments })
    end

    it "can be opened again after the block raised" do
      begin
        open_state { raise IOError, "gone" }
      rescue IOError
        nil
      end

      assert_equal(:opened, open_state { :opened })
    end
  end

  describe ".open_beside" do
    def open_beside(path = dir, &)
      Lyre::State.open_beside(path, profile: Lyre::Profile.new(profile_dir), &)
    end

    def problem(path)
      open_beside(path) { flunk }
    rescue Lyre::Invalid => e
      e.message
    end

    def open_state(&) = Lyre::State.open(dir, profile: Lyre::Profile.new(profile_dir), &)

    it "refuses a folder that may not hold the state, naming it" do
      path = File.join(profile_dir, "state")

      assert_match(/\A#{path}: the state folder cannot be inside the profile/, problem(path))
    end

    it "refuses a folder that no Lyre has used, and leaves it as it is" do
      FileUtils.mkdir(dir, mode: 0o700)

      assert_equal(["#{dir}: no Lyre has used it yet", []], [problem(dir), Dir.children(dir)])
    end

    it "refuses a folder that cannot be found" do
      path = File.join(root, "missing", "state")

      assert_match(/\A#{path}: cannot be the state folder: No such file or directory/, problem(path))
    end

    it "holds the writes of a Lyre that uses the folder" do
      quiet = open_state { |state|
        write = nil
        saved = open_beside do |beside|
          beside.hold_writes do
            write = Thread.new { state.sessions.append("a", SessionHeader.build) }
            write.join(0.05)
            state.sessions.list
          end
        end

        write.join
        [saved, state.sessions.list.map(&:id)]
      }

      assert_equal([[], ["a"]], quiet)
    end
  end

  describe ".fill" do
    def fill(path = dir, &use)
      use ||= -> (folder) { File.write(File.join(folder, "a"), "") }
      Lyre::State.fill(path, profile: Lyre::Profile.new(profile_dir), &use)
    end

    def problem(path = dir)
      fill(path)
      nil
    rescue Lyre::Invalid => e
      e.message
    end

    it "refuses a folder that may not hold the state" do
      path = File.join(profile_dir, "state")

      assert_match(/\A#{path}: the state folder cannot be inside the profile/, problem(path))
    end

    it "refuses a folder it cannot create" do
      path = File.join(root, "missing", "state")

      assert_match(/\A#{path}: cannot be the state folder: No such file or directory/, problem(path))
    end

    it "refuses a folder that a Lyre has open" do
      found = Lyre::State.open(dir, profile: Lyre::Profile.new(profile_dir)) { problem }

      assert_equal("#{dir}: another Lyre is using the state folder", found)
    end

    it "refuses a folder that is not empty, and leaves it unlocked" do
      fill

      assert_equal(["#{dir}: it is not empty, and a restore never replaces anything"] * 2, [problem, problem])
    end

    it "fills a missing folder, while no Lyre can open it" do
      during = nil
      fill do |folder|
        File.write(File.join(folder, "a"), "")
        during = problem
      end

      assert_equal(
        ["#{dir}: a restore into it did not finish; delete everything in it and restore again", %w[a lock]],
        [during, Dir.children(dir).sort]
      )
    end
  end
end
