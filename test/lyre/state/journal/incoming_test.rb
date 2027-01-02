# frozen_string_literal: true

require "test_helper"
require "support/owner_prompt"

describe Lyre::State::Journal::Incoming do
  let(:incoming) { Lyre::State::Journal::Incoming.new }

  def receive(id, room: "!home")
    message = Lyre::Channel::Message.new(
      channel: "matrix",
      room:,
      sender: "@owner",
      text: "Hello",
      id:,
      sent_at: Time.at(1.5),
      reply_to: nil,
      attachments: []
    )
    incoming.apply(Lyre::State::Journal::Incoming.line_of(message))
    message
  end

  def apply(type, **line) = incoming.apply({type:, **line})

  describe "#known?" do
    it "knows an open message also after the position has moved" do
      %w[$1 $2].each { |id| receive(id) }
      apply("done", id: "$2")
      before = %w[$1 $2 $3].map { |id| incoming.known?(id) }
      apply("position", position: "s1")

      assert_equal(
        [[true, true, false], [true, false, false]],
        [before, %w[$1 $2 $3].map { |id| incoming.known?(id) }]
      )
    end
  end

  describe "#apply" do
    it "notes that a message is answered with its last text, not with another" do
      %w[$1 $2 $3].each { |id| receive(id) }
      apply("text", id: "a", cause: "$1", last: false)
      apply("text", id: "b", cause: "$2", last: true)
      apply("answered", id: "$3")

      assert_equal([false, true, true], incoming.entries.map(&:answered))
    end

    it "remembers the room of the last message, not that of a run" do
      receive("$1", room: "!work")
      receive("$2")
      prompt = OwnerPrompt.build("Hi", source: "job")
      run = Lyre::State::Journal::Run.new(id: "run-1", room: "!work", prompt:, sent_at: Time.at(2))
      incoming.apply(Lyre::State::Journal::Incoming.line_of(run))

      assert_equal(["!home", run], [incoming.room, incoming.entries.last.cause])
    end

    it "keeps a text that a job has said" do
      saying = Lyre::State::Journal::Saying.new(id: "run-1", room: "!home", text: "Call.", job: "garage")
      incoming.apply(Lyre::State::Journal::Incoming.line_of(saying))

      assert_equal([saying], incoming.entries.map(&:cause))
    end

    it "takes the prompt of the turn that started" do
      message = receive("$1")
      prompt = OwnerPrompt.build("[20:15] Hello", said: "Hello")
      apply("started", id: "$1", prompts: [prompt.to_h])

      assert_equal(
        [Lyre::State::Journal::Incoming::Entry.new(cause: message, turn: "$1", prompts: [prompt], answered: false)],
        incoming.entries
      )
    end
  end

  describe "#apply with a message that joined a turn" do
    it "takes the turn and the prompt, and an answer to one for an answer to all of the turn" do
      %w[$1 $2 $3].each { |id| receive(id) }
      prompt = OwnerPrompt.build("Hello")
      apply("joined", id: "$2", turn: "$1", prompt: prompt.to_h)
      apply("text", id: "a", cause: "$1", last: true)

      assert_equal(
        [["$1", [], true], ["$1", [prompt], true], ["$3", [], false]],
        incoming.entries.map { |entry| [entry.turn, entry.prompts, entry.answered] }
      )
    end
  end

  describe "#lines" do
    it "holds nothing at first" do
      assert_empty(incoming.lines)
    end

    it "says in a new file what is open and where the last message was" do
      receive("$1")
      apply("started", id: "$1", prompts: [OwnerPrompt.build("Hello").to_h])
      receive("$4")
      apply("joined", id: "$4", turn: "$1", prompt: OwnerPrompt.build("Bye").to_h)
      apply("answered", id: "$1")
      receive("$2", room: "!last")
      apply("done", id: "$2")
      receive("$3")
      apply("room", room: "!last")
      copy = Lyre::State::Journal::Incoming.new
      incoming.lines.each { |line| copy.apply(line) }

      assert_equal([incoming.entries, "!last"], [copy.entries, copy.room])
    end
  end
end
