# frozen_string_literal: true

require "test_helper"
require "support/forgetful_folder"
require "support/reminders"

describe Lyre::State::Eraser do
  let(:forgetful) { ForgetfulFolder.new }
  let(:eraser) { forgetful.folder.eraser }
  let(:quotes) { ["my sister Ann"] }
  let(:words) { "my sister Ann" }
  let(:session) { "runtime/sessions/a.jsonl" }
  let(:noon) { "2026-01-02T12:00:00.000Z" }

  after { forgetful.remove }

  def line(content, source: "owner", at: noon, **)
    {type: "message", recorded_at: at, message: {role: "user", content:, source:, **}}
  end

  def chat(name, *lines) = forgetful.write(name, {type: "episode", id: "a"}, *lines)

  def found = eraser.find(quotes)

  def types(name = session) = forgetful.read(name).map { |line| line.fetch(:type) }

  def inode(name) = File.stat(File.join(forgetful.folder.dir, name)).ino

  def forgetting? = forgetful.read(".forgetting").any? { |saved| saved.fetch(:quotes).any? }

  describe "#find" do
    it "finds nothing in an empty folder" do
      result = found

      assert_equal([0, 0, 0, 0, []], [result.messages, result.facts, result.notes, result.skills, result.days])
    end

    it "counts each message once, and not what a tool or Lyre said" do
      chat(
        session,
        line(words),
        line(words, carried: true),
        line(words, source: "tool"),
        line("[context] #{words}", said: "Hello"),
        line("Something else")
      )

      assert_equal(1, found.messages)
    end

    it "counts a message whose file has the words in its name" do
      chat(session, line("Look", attachments: [{kind: "file", filename: "my_sister_Ann.csv"}]))

      assert_equal(1, eraser.find(["sister_Ann"]).messages)
    end

    it "counts a message once that a copy of before a migration has too" do
      chat(session, line(words, ref: "$1"))
      chat("before-3/#{session}", line(words))

      assert_equal(1, found.messages)
    end

    it "counts what was noted" do
      %w[memory/USER.md episodes/a.md skills/plan/SKILL.md].each { |file| forgetful.learn(file, words) }
      result = found

      assert_equal([1, 1, 1], [result.facts, result.notes, result.skills])
    end

    it "counts reminders, and an offered check-in once, whatever became of it" do
      reminder = Lyre::Reminders::Format.dump(Reminders.build(cron: "0 9 * * *", text: "Call\nmy sister Ann"))
      forgetful.learn("jobs.yml", reminder)
      offer = {type: "offer", episode: "a", kind: "reminder", name: reminder, recorded_at: noon}
      chat(session, offer, offer, {**offer, name: "Something else"}, {**offer, kind: "skill"})
      result = found

      assert_equal([1, 1, 2], [result.reminders, result.offers, result.days.size])
    end

    it "gives the days of the messages and of the changes, in their order" do
      forgetful.learn("memory/USER.md", words)
      forgetful.learn("memory/USER.md", "Something else")
      chat(session, line(words), line(words, at: "2026-01-02T12:30:00.000Z"))

      assert_equal([Time.at(0).to_date, Date.new(2026, 1, 2)], found.days.map(&:to_date))
    end
  end

  describe "#erase" do
    it "keeps the place, the time and the source of a message" do
      chat(session, line(words, ref: "$1"), {type: "closing", reason: "quiet", recorded_at: noon})
      eraser.erase(found)

      assert_equal(
        [line("[deleted]", ref: "$1"), {type: "closing", reason: "quiet", recorded_at: noon}],
        forgetful.read(session).drop(1)
      )
    end

    it "deletes the name of a file" do
      file = {kind: "file", media_type: "text/csv", sha256: "abc", filename: "#{words}.csv"}
      chat(session, line("Look", attachments: [file]))
      eraser.erase(found)

      assert_equal(
        [{**file, filename: "[deleted]"}],
        forgetful.read(session).fetch(1).fetch(:message).fetch(:attachments)
      )
    end

    it "deletes every file that has not arrived yet, because nobody can look into all of them" do
      journal = Lyre::State::Journal.new(
        File.join(forgetful.folder.dir, "runtime/journals/matrix.jsonl").tap { |path|
          FileUtils.mkdir_p(File.dirname(path))
        },
        Lyre::State::WriteLock.new(forgetful.folder.dir)
      )
      file = journal.write_file("$1", "!home", "x", filename: "#{words}.csv", caption: words)
      eraser.erase(found)

      assert_equal([nil, []], [journal.file_of(file.id), forgetful.files_with(words)])
    end

    it "closes an open episode, and tells which ones it changed" do
      chat(session, line(words))
      chat("runtime/sessions/b.jsonl", line("Something else"))

      assert_equal(
        [["a"], %w[episode message closing], %w[episode message]],
        [
          eraser.erase(found),
          types,
          types("runtime/sessions/b.jsonl")
        ]
      )
    end

    it "does not write a file without the words again" do
      chat(session, line("Something else"))
      before = inode(session)
      eraser.erase(found)

      assert_equal(before, inode(session))
    end

    it "deletes words that came after they were looked for" do
      chat(session, line("Something else"))
      earlier = found
      chat(session, line(words))
      eraser.erase(earlier)

      assert_empty(forgetful.files_with(words))
    end

    it "drops a line that a crash cut off, because it can hold the words" do
      path = chat(session, line("Something else"))
      File.write(path, "{\"type\":\"message\",\"content\":\"my sister Ann", mode: "a")
      eraser.erase(found)

      assert_equal([[], %w[episode message]], [forgetful.files_with(words), types])
    end

    it "deletes a note with the words, and lets the episode be reviewed again" do
      chat(session, line("Hello"), {type: "closing"}, {type: "review", lines: []})
      forgetful.learn("episodes/a.md", "It was about my sister Ann.")
      eraser.erase(found)

      assert_equal([[], %w[episode message closing]], [forgetful.files_with(words), types])
    end

    it "deletes the words from the journal, the log of changes, and copies of before a migration or a restore" do
      forgetful.write("runtime/journals/matrix.jsonl", {type: "received", id: "$1", text: words})
      forgetful.write("before-3/runtime/sessions/a.jsonl", {type: "message", message: {content: words}})
      forgetful.learn("memory/USER.md", words)
      eraser.erase(found)

      assert_empty(forgetful.files_with(words))
    end

    it "deletes the words from every file of the state folder" do
      folder = forgetful.folder
      reminders = Lyre::Reminders.new(folder.learned)
      check_in = Reminders.build(cron: "0 9 * * *", text: "How is she?", about: "I visit\nMatilda")
      [check_in, Reminders.build(cron: "0 8 * * *", text: "Water the plants")].each { |reminder|
        reminders.add(reminder, episode: "a")
      }
      skill = Lyre::SkillText.render("visit-matilda", "Plans a visit", "Steps")
      %w[offers skills].each { |kind| forgetful.learn("#{kind}/visit-matilda/SKILL.md", skill) }
      offers = {"reminder" => Lyre::Reminders::Format.dump(check_in), "skill" => "visit-matilda"}.map { |kind, name|
        {type: "offer", episode: "a", kind:, name:, status: "waiting", recorded_at: noon}
      }
      chat(session, line("Matilda is my sister"), *offers)
      last_runs = folder.last_runs
      last_runs.watch(%w[visits brief], folder.now)
      {"visits" => "Matilda\ncomes at noon", "brief" => "Rain"}.each { |name, text|
        last_runs.tell(name, text, folder.now)
      }
      eraser.erase(eraser.find(["Matilda"]))

      assert_equal(
        [[], [], ["Water the plants"], [nil, "Rain"]],
        [
          forgetful.files_with("Matilda"),
          forgetful.files_with("matilda"),
          reminders.all.map { |saved| saved.reminder.text },
          %w[visits brief].map { |name| last_runs.last_told(name)&.text }
        ]
      )
    end

    it "keeps the other facts of a memory file" do
      ["Has a dog", words].each { |text| forgetful.learn("memory/USER.md", text) }
      eraser.erase(found)

      assert_equal(["Has a dog"], forgetful.folder.learned.entries("memory/USER.md"))
    end

    it "deletes files that a crash left half written" do
      forgetful.write("runtime/sessions/a.jsonl.new", line(words))
      eraser.erase(found)

      assert_empty(forgetful.files_with(words))
    end
  end

  describe "#finish" do
    it "does nothing when no deletion was cut off" do
      chat(session, line(words))
      eraser.finish

      assert_equal([session], forgetful.files_with(words))
    end

    it "keeps in mind that the sandbox still has to be reset" do
      eraser.erase(found)
      eraser.finish
      left = eraser.workspaces_left?
      2.times { eraser.workspaces_erased }

      assert_equal([true, false], [left, eraser.workspaces_left?])
    end

    it "does the rest of a deletion that was cut off between two files" do
      %w[a b].each { |id| chat("runtime/sessions/#{id}.jsonl", line(words)) }
      blocker = File.join(forgetful.folder.dir, "runtime/sessions/b.jsonl.new")
      blocked = begin
        FileUtils.mkdir(blocker)
        eraser.erase(found)
      rescue Errno::EISDIR
        [forgetful.files_with(words), forgetting?]
      end

      FileUtils.rmdir(blocker)
      eraser.finish

      assert_equal(
        [[[".forgetting", "runtime/sessions/b.jsonl"], true], [], false],
        [blocked, forgetful.files_with(words), forgetting?]
      )
    end
  end
end
