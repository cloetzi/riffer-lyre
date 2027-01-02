# frozen_string_literal: true

require "test_helper"

describe Lyre::History do
  def entry(source, content, **rest)
    role = {
      "owner" => "user",
      "lyre" => "system",
      "model" => "assistant",
      "tool" => "tool",
      "job" => "user"
    }.fetch(source)
    message = {role:, content:, source:, **rest}
    Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at: "2026-01-02T03:04:05.000Z")
  end

  def owner(content, **) = entry("owner", content, **)

  def model(content, **) = entry("model", content, **)

  def tool = entry("tool", "noon", tool_call_id: "1", name: "clock")

  def line(text) = Lyre::State::Line.new(text:, recorded_at: "2026-01-02T03:04:05.000Z")

  describe ".last_said" do
    def last_said(entries, count = 6)
      Lyre::History.last_said(entries, count).map { |entry|
        entry.message.fetch(:said) { entry.message.fetch(:content) }
      }
    end

    it "is empty when nothing is to be carried" do
      assert_empty(last_said([owner("First")], 0))
    end

    it "leaves out what neither the owner nor the model wrote" do
      assert_equal(
        %w[First One.],
        last_said([entry("lyre", "Be terse."), owner("First"), tool, model("One.")])
      )
    end

    it "leaves out the images that a tool returned" do
      images = entry("tool", "[Images]", role: "user", attachments: [{kind: "photo", sha256: "a"}])

      assert_equal(%w[First One.], last_said([owner("First"), tool, images, model("One.")]))
    end

    it "leaves out a message without text" do
      assert_equal(%w[First], last_said([owner("First"), model(" ")]))
    end

    it "keeps the text, source and time of a message and marks it as carried" do
      call = {id: "1", call_id: "1", name: "clock", arguments: "{}"}
      carried = Lyre::History.last_said([owner("First"), model(" Let me see.\n", tool_calls: [call])], 2).last

      assert_equal(
        [{role: "assistant", content: " Let me see.\n", source: "model", carried: true}, "2026-01-02T03:04:05.000Z"],
        [carried.message, carried.recorded_at]
      )
    end

    it "takes the owner's own words, with their time, and the id of their message" do
      message = entry("owner", "In reply to: Zero\n[Fri 2026-01-02 03:03] First", said: "First", ref: "$1")
      carried = Lyre::TimeZone.use("Asia/Tokyo") { Lyre::History.last_said([message], 1) }
      content = "[Fri 2026-01-02 12:04] First"

      assert_equal(
        [{role: "user", content:, source: "owner", ref: "$1", said: "First", carried: true}],
        carried.map(&:message)
      )
    end

    it "has a word in place of an attachment, also a second time, and names its file no more" do
      sent = {kind: "photo", media_type: "image/jpeg", sha256: "abc"}
      once = Lyre::History.last_said([owner("[photo]", said: "", attachments: [sent])], 1)
      message = once.first.message

      assert_equal(
        ["[photo]", "", [{**sent, sha256: nil}], once],
        [
          message.fetch(:content).split("] ", 2).last,
          *message.values_at(:said, :attachments),
          Lyre::History.last_said(once, 1)
        ]
      )
    end

    it "puts the time in front of a message once, however often it is carried" do
      once = Lyre::History.last_said([owner("First")], 1)

      assert_equal(once, Lyre::History.last_said(once, 1))
    end

    it "takes a line of Lyre as something that it said, also a second time" do
      once = Lyre::History.last_said([owner("First"), line("Stopped.")], 2)

      assert_equal(
        [{role: "assistant", content: "Stopped.", source: "lyre", carried: true}, once],
        [once.last.message, Lyre::History.last_said(once, 2)]
      )
    end

    it "does not start with a line of Lyre" do
      assert_empty(last_said([line("I was away.")]))
    end

    it "takes what a job asked and said, and may start with either" do
      asked = entry("job", "What is on today?")
      said = entry("job", "Call.", role: "assistant", job: "garage")

      assert_equal(
        [
          [["What is on today?", "job", nil], ["Rain at noon.", "model", nil], ["Call.", "job", "garage"]],
          [["Call.", "job", "garage"]]
        ],
        [3, 1].map { |count|
          Lyre::History
            .last_said([asked, model("Rain at noon."), said], count)
            .map { |entry| entry.message.values_at(:content, :source, :job) }
        }
      )
    end

    it "leaves out a job's turn that had nothing to say, but not what came in between" do
      silent = [entry("job", "Anything new?"), model("Let me look."), tool, model("NOTHING"), line("No tools.")]

      assert_equal(["First", "NOTHING", "No tools."], last_said([owner("First"), model("NOTHING"), *silent]))
    end

    it "does not start with an answer whose question was cut off" do
      assert_equal(%w[Second Two.], last_said([owner("First"), model("One."), owner("Second"), model("Two.")], 3))
    end
  end

  describe ".before_last_turn" do
    it "leaves out the messages of the turn and the lines written in it" do
      earlier = [owner("First"), line("Stopped."), model("One.")]

      assert_equal(
        earlier,
        Lyre::History.before_last_turn([*earlier, owner("Second"), line("No."), model("Two.")], messages: 2)
      )
    end
  end

  describe ".turn_of" do
    let(:first) { [entry("owner", "First", ref: "$1"), model("Let me see."), tool] }

    it "is empty for a message that was never saved" do
      assert_empty(Lyre::History.turn_of(first, ["$2"]))
    end

    it "is the message and what the model did for it" do
      assert_equal(
        first,
        Lyre::History.turn_of(
          [model("Hi."), *first, line("Stopped."), entry("lyre", "It is Friday."), owner("Second")],
          ["$1"]
        )
      )
    end

    it "is empty without an id" do
      assert_empty(Lyre::History.turn_of([model("Hi."), *first], []))
    end

    it "takes the messages that joined it" do
      joined = [*first, owner("Second", ref: "$2"), model("Two.")]

      assert_equal(joined, Lyre::History.turn_of([*joined, owner("Third", ref: "$3")], ["$1", "$2"]))
    end

    it "ends where a job starts" do
      assert_equal(first, Lyre::History.turn_of([*first, entry("job", "Check the mail"), model("None.")], ["$1"]))
    end
  end
end
