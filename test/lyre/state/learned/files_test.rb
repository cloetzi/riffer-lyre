# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::Learned::Files do
  let(:dir) { File.join(root, "learned") }
  let(:root) { Dir.mktmpdir }
  let(:files) { Lyre::State::Learned::Files.new(dir) }
  let(:user) { "memory/USER.md" }
  let(:skill) { "skills/plan/SKILL.md" }

  after { FileUtils.remove_entry(root) }

  def change(id, *edits)
    Lyre::State::Learned::Change.new(id:, at: "2026-01-02", source: "model", episode: "a", undoes: nil, edits:)
  end

  def edit(before, after, file: user) = Lyre::State::Learned::Edit.new(file:, before:, after:)

  def path(name) = File.join(dir, name)

  def cut_off_by(folder)
    FileUtils.mkdir_p(path(folder))
    begin
      files.save({user => "A\n", skill => "S\n"}, change(1, edit(nil, "A"), edit(nil, "S", file: skill)))
    rescue Errno::EISDIR
      nil
    end

    FileUtils.rmdir(path(folder))
  end

  def saved = [files.read(user), files.read(skill), files.changes.map(&:id)]

  it "is empty at first" do
    files.finish

    assert_equal(["", "", []], saved)
  end

  it "reads broken letters as replacement characters" do
    FileUtils.mkdir_p(path("memory"))
    File.binwrite(path(user), "Caf\xE9\n")

    assert_equal("Caf\uFFFD\n", files.read(user))
  end

  it "saves files and the change that made them" do
    made = change(1, edit(nil, "Tee, grün"))
    files.save({user => "Tee, grün\n"}, made)

    assert_equal(["Tee, grün\n", "Tee, grün\n", [made]], [files.read(user), files.known(user), files.changes])
  end

  it "lets only its own user read them" do
    files.save({user => "A\n"}, change(1, edit(nil, "A")))
    modes = ["", "memory", user, ".known/#{user}", "log.jsonl"].map { |name| File.stat(path(name)).mode & 0o777 }

    assert_equal([0o700, 0o700, 0o600, 0o600, 0o600], modes)
  end

  it "removes a file without content, and its folder" do
    files.save({skill => "S\n"}, change(1, edit(nil, "S", file: skill)))
    files.save({skill => ""}, change(2, edit("S", nil, file: skill)))

    assert_equal(["", false], [files.read(skill), File.exist?(path("skills/plan"))])
  end

  it "logs no change without edits" do
    files.save({user => "A\n"}, change(1))

    assert_equal([["A\n"], []], [[files.read(user)], files.changes])
  end

  it "does nothing of a change that it could not note" do
    cut_off_by(".unfinished.new")
    files.finish

    assert_equal(["", "", []], saved)
  end

  it "does the rest of a change that was cut off between two files" do
    cut_off_by("#{skill}.new")
    before = saved
    files.finish

    assert_equal([["A\n", "", []], ["A\n", "S\n", [1]]], [before, saved])
  end

  it "logs a change once when it was cut off after that" do
    files.save({user => "A\n"}, change(1, edit(nil, "A")))
    line = JSON.parse(File.read(path("log.jsonl")))
    File.write(path(".unfinished"), JSON.generate({files: [{file: user, content: "A\n"}], change: line}))
    files.finish

    assert_equal(["A\n", "", [1]], saved)
  end

  it "keeps an edit by hand that came after a change was cut off" do
    files.save({user => "A\n"}, change(1, edit(nil, "A")))
    line = {**JSON.parse(File.read(path("log.jsonl"))), "id" => 2}
    File.write(path(".unfinished"), JSON.generate({files: [{file: user, content: "B\n"}], change: line}))
    File.write(path(user), "By hand\n")
    files.finish

    assert_equal(["By hand\n", "B\n"], [files.read(user), files.known(user)])
  end
end
