# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/owner_prompt"
require "tmpdir"

describe Lyre::State::Journal do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "matrix.jsonl") }
  let(:prompt) { OwnerPrompt.build("[20:15] Hello", ref: "$1", said: "Hello") }
  let(:writes) { Lyre::State::WriteLock.new(dir, patience: 0) }
  let(:brief) { Lyre::State::Journal::Run.new(id: "run-1", room: "!work", prompt:, sent_at: Time.at(2.5)) }
  let(:journal) { Lyre::State::Journal.new(path, writes, longest: 6) }

  after { FileUtils.remove_entry(dir) }

  def received(id, room: "!home")
    Lyre::Channel::Message.new(
      channel: "matrix",
      room:,
      sender: "@owner",
      text: "Hello \u{1F44B}",
      id:,
      sent_at: Time.at(1.5),
      reply_to: nil,
      attachments: []
    )
  end

  def reopened = Lyre::State::Journal.new(path, writes)

  def contents(journal) = [journal.entries, journal.texts, journal.room, journal.position]

  def fill
    journal.receive(received("$1"))
    journal.start("$1", [prompt])
    arrived = journal.write("$1", "!home", "Let me look.", last: false)
    journal.write("$1", "!home", "Noon.", last: true)
    journal.arrive(arrived.id, [Lyre::Channel::Shown.new(id: "$shown", text: "Let me look.")])
    journal.receive(brief)
    journal.start("run-1", [prompt])
  end

  it "is empty at first" do
    assert_equal([[], [], nil, nil], contents(journal))
  end

  it "notes nothing while another command holds the folder" do
    begin
      writes.alone { journal.receive(received("$1")) }
    rescue Errno::ETIMEDOUT => e
      failure = e.class
    end

    assert_equal([Errno::ETIMEDOUT, [], []], [failure, journal.entries, reopened.entries])
  end

  it "has the attachments of a message and of its prompts after a restart, without their bytes" do
    message = received("$1").with(attachments: [Attachments.photo])
    sent = [Attachments.photo(sha256: "abc"), Attachments.photo(kind: "voice")]
    joined = prompt.with(ref: "$2", attachments: sent)
    journal.receive(message)
    journal.receive(received("$2"))
    journal.start("$1", [prompt.with(attachments: sent)])
    journal.join("$1", joined)
    first, second = reopened.entries

    assert_equal(
      [message, [prompt.with(attachments: sent)], [joined]],
      [first.cause, first.prompts, second.prompts]
    )
  end

  it "reads what it has noted" do
    fill

    assert_equal(
      [contents(journal), %w[$1 run-1], ["Noon."]],
      [contents(reopened), reopened.entries.map { |entry| entry.cause.id }, reopened.texts.map(&:text)]
    )
  end

  it "knows a finished message until the position has moved past it" do
    journal.receive(received("$1"))
    journal.finish("$1")
    before = reopened.known?("$1")
    journal.move_to("s1")

    assert_equal([true, false, "s1"], [before, reopened.known?("$1"), reopened.position])
  end

  it "writes the same position only once" do
    200.times { journal.move_to("s1") }

    assert_equal([1, "s1"], [File.readlines(path).size, reopened.position])
  end

  it "moves past a message also when the position stays the same" do
    journal.move_to("s1")
    journal.receive(received("$1"))
    journal.finish("$1")
    journal.move_to("s1")

    refute(reopened.known?("$1"))
  end

  it "finds what a reply is about, whoever wrote it, also after it got long" do
    fill
    journal.finish("$1")
    journal.move_to("s1")

    assert_equal(
      ["Hello \u{1F44B}", "Let me look."],
      %w[$1 $shown].map { |id| reopened.piece_of(id, "!home") }
    )
  end

  it "goes by what is in the file, so that deleted words stay deleted" do
    fill
    File.write(path, File.read(path).gsub("Hello", "[deleted]"))
    piece = journal.piece_of("$1", "!home")
    journal.move_to("s1")

    assert_equal(["[deleted] \u{1F44B}", false], [piece, File.read(path).include?("Hello")])
  end

  it "keeps only what is open, the last messages, the last room and the position when it gets long" do
    fill
    journal.receive(received("$2", room: "!last"))
    journal.finish("$2")
    journal.move_to("s1")

    assert_equal([11, contents(journal)], [File.readlines(path).size, contents(reopened)])
  end

  it "gets shorter only when no other command holds the folder" do
    shared = []
    counting = Object.new
    counting.define_singleton_method(:share) do |&write|
      shared << :share
      write.call
    end

    Lyre::State::Journal.new(path, counting, longest: 0).move_to("s1")

    assert_equal(%i[share share], shared)
  end

  it "deletes a file with the last trace of its message, and what a crash has left" do
    journal.receive(received("$1"))
    file = journal.write_file("$1", "!home", "a,b", filename: "a.csv", caption: "")
    waiting = reopened.file_of(file.id)
    journal.finish("$1")
    File.write(File.join(dir, "matrix.files/left.new"), "a")
    reopened

    assert_equal([file.id, []], [File.basename(waiting), Dir.children(File.join(dir, "matrix.files"))])
  end
end
