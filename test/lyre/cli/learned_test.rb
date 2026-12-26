# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "stringio"
require "support/profile_folder"
require "tmpdir"

describe Lyre::CLI::Learned do
  let(:folder) { ProfileFolder.new }
  let(:dir) { Dir.mktmpdir }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }
  let(:user) { Lyre::State::Learned::USER }
  let(:day) { Time.at(0).strftime("%F %R") }

  after do
    folder.remove
    FileUtils.remove_entry(dir)
  end

  def open_state(&) = Lyre::State.open(dir, profile: Lyre::Profile.new(folder.path), &)

  def learn(file, before, after)
    open_state do |state|
      edit = Lyre::State::Learned::Edit.new(file:, before:, after:)
      state.learned(clock: -> { Time.at(0) }).change([edit], source: "model", episode: nil, max_chars: 1000)
    end
  end

  def result_of(status) = [status, out.string, err.string]

  describe ".list" do
    def list = result_of(Lyre::CLI::Learned.list(dir, out:, err:))

    it "refuses a folder that no Lyre has used" do
      assert_equal([1, "", "#{dir}: no Lyre has used it yet\n"], list)
    end

    it "says why it failed" do
      learn(user, nil, "Likes tea")
      FileUtils.rm(File.join(dir, "learned", user))
      FileUtils.mkdir(File.join(dir, "learned", user))

      assert_match(/\A\[1, "", "what Lyre learned cannot be read or changed: Is a directory/, list.inspect)
    end

    it "says that there is nothing" do
      open_state(&:itself)

      assert_equal([0, "Lyre has learned nothing yet.\n", ""], list)
    end

    it "shows when a reminder comes, and which one is no reminder" do
      learn(Lyre::Reminders::FILE, nil, "- at: \"1970-01-08 09:00\"\n  text: \"Call\"")
      learn(Lyre::Reminders::FILE, nil, "- at: soon")
      Lyre::CLI::Learned.list(dir, out:, err:, clock: -> { Time.at(0) })

      assert_equal(
        <<~TEXT,
          jobs.yml
          - Thursday, 8 January, 09:00: Call
            (#{day}, change 1)
          - - at: soon
            (Lyre does not understand this one and leaves it alone.)
            (#{day}, change 2)
        TEXT
        out.string
      )
    end

    it "shows each text with its last change, while a Lyre runs" do
      learn(user, nil, "Likes tea")
      learn(user, nil, "Has a cat")
      learn(user, "Likes tea", "Likes \e[31mgreen tea")
      learn(Lyre::State::Learned.skill("tea"), nil, "Boil water\nWait")
      shown = open_state { list }

      assert_equal(
        [
          0,
          <<~TEXT,
            memory/USER.md
            - Likes [31mgreen tea
              (#{day}, change 3)
            - Has a cat
              (#{day}, change 2)

            skills/tea/SKILL.md
            - Boil water
              Wait
              (#{day}, change 4)
          TEXT
                  ""
        ],
        shown
      )
    end
  end

  describe ".list with skills" do
    it "says which one waits for an answer and which one the profile replaces" do
      %w[skills/greet skills/tea offers/plan].each { |name| learn("#{name}/SKILL.md", nil, "Steps") }
      open_state { |state| state.keep_profile_skills(["greet"]) }
      Lyre::CLI::Learned.list(dir, out:, err:)

      assert_equal(
        [
          "offers/plan/SKILL.md (offered, waits for your \"yes\")",
          "skills/greet/SKILL.md (not used, because the profile has a skill with this name)",
          "skills/tea/SKILL.md"
        ],
        out.string.lines(chomp: true).grep(/SKILL/)
      )
    end
  end

  describe ".log" do
    def log = result_of(Lyre::CLI::Learned.log(dir, out:, err:))

    it "says that there is nothing" do
      open_state(&:itself)

      assert_equal([0, "Lyre has learned nothing yet.\n", ""], log)
    end

    it "shows the newest change first, with what it changed" do
      learn(user, nil, "Likes tea")
      learn(user, "Likes tea", "Likes\ecoffee")
      open_state { |state| state.learned(clock: -> { Time.at(0) }).undo(2, source: "owner") }
      learn(user, "Likes tea", nil)

      assert_equal(
        [
          0,
          <<~TEXT,
            4  #{day}  model
              memory/USER.md
              - Likes tea
            3  #{day}  owner, takes back change 2
              memory/USER.md
              - Likescoffee
              + Likes tea
            2  #{day}  model
              memory/USER.md
              - Likes tea
              + Likescoffee
            1  #{day}  model
              memory/USER.md
              + Likes tea
          TEXT
                  ""
        ],
        log
      )
    end
  end

  describe ".undo" do
    def undo(id) = result_of(Lyre::CLI::Learned.undo(dir, id, out:, err:))

    it "refuses an unknown change" do
      open_state(&:itself)

      assert_equal([1, "", "nothing was undone: there is no change 7\n"], undo(7))
    end

    it "names the later change that is in the way" do
      learn(user, nil, "Likes tea")
      learn(user, "Likes tea", "Likes coffee")

      assert_equal([1, "", "nothing was undone: change 2 changed the same text later\n"], undo(1))
    end

    it "takes a change back as the owner" do
      learn(user, nil, "Likes tea")
      result = undo(1)
      learned = open_state { |state| state.learned(clock: -> { Time.at(0) }) }

      assert_equal(
        [
          [0, "Change 1 is undone, as change 2. Each conversation notices with its next episode.\n", ""],
          [],
          "owner"
        ],
        [result, learned.entries(user), learned.changes.last.source]
      )
    end
  end
end
