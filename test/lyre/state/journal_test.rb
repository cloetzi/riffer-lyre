# frozen_string_literal: true

require "test_helper"
require "support/owner_prompt"
require "tmpdir"

describe Lyre::State::Journal do
  let(:dir) { Dir.mktmpdir }
  let(:path) { File.join(dir, "matrix.jsonl") }
  let(:prompt) { OwnerPrompt.build("[20:15] Hello", ref: "$1", said: "Hello") }
  let(:writes) { Lyre::State::WriteLock.new(dir, patience: 0) }
  let(:journal) { Lyre::State::Journal.new(path, writes, longest: 4) }

  after { FileUtils.remove_entry(dir) }

  def received(id)
    Lyre::Channel::Message.new(
      channel: "matrix",
      room: "!home",
      sender: "@owner",
      text: "Hello \u{1F44B}",
      id:,
      sent_at: Time.at(1.5)
    )
  end

  def reopened = Lyre::State::Journal.new(path, writes)

  def text(text, last:) = Lyre::State::Journal::Text.new(text:, last:)

  def answer_one
    journal.receive(received("$1"))
    journal.start("$1", prompt)
    journal.write("$1", "Let me look.", last: false)
    journal.write("$1", "Noon.", last: true)
    journal.answer("$1")
  end

  it "is empty at first" do
    assert_equal([[], nil, false], [journal.entries, journal.position, journal.known?("$1")])
  end

  it "notes nothing while another command holds the folder" do
    begin
      writes.alone { journal.receive(received("$1")) }
    rescue Errno::ETIMEDOUT => e
      failure = e.class
    end

    assert_equal([Errno::ETIMEDOUT, [], []], [failure, journal.entries, reopened.entries])
  end

  it "keeps an open message with all that happened to it" do
    answer_one
    texts = [text("Let me look.", last: false), text("Noon.", last: true)]

    assert_equal(
      [[Lyre::State::Journal::Entry.new(message: received("$1"), prompt:, texts:, answered: true)], texts],
      [reopened.entries, reopened.texts("$1")]
    )
  end

  it "numbers the texts of a message" do
    journal.receive(received("$1"))

    assert_equal([0, 1], Array.new(2) { journal.write("$1", "Text", last: false) })
  end

  it "knows whether a message is answered, with a last text or without any" do
    %w[$1 $2 $3].each { |id| journal.receive(received(id)) }
    journal.write("$1", "Let me look.", last: false)
    journal.write("$2", "Noon.", last: true)
    journal.answer("$3")

    assert_equal([false, true, true], %w[$1 $2 $3].map { |id| journal.answered?(id) })
  end

  it "knows a finished message until the position has moved past it" do
    journal.receive(received("$1"))
    journal.finish("$1")
    before = reopened.known?("$1")
    journal.move_to("s1")

    assert_equal([true, false, "s1"], [before, reopened.known?("$1"), reopened.position])
  end

  it "knows an open message also after the position has moved" do
    journal.receive(received("$1"))
    journal.move_to("s1")

    assert_equal([[received("$1")], true], [reopened.entries.map(&:message), reopened.known?("$1")])
  end

  it "keeps only the open messages and the position when it gets long" do
    answer_one
    journal.receive(received("$2"))
    journal.receive(received("$3"))
    journal.finish("$3")
    journal.move_to("s1")
    journal.finish("$2")

    assert_equal([8, journal.entries, "s1"], [File.readlines(path).size, reopened.entries, reopened.position])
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
end
