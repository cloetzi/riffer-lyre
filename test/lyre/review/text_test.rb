# frozen_string_literal: true

require "test_helper"

describe Lyre::Review::Text do
  def entry(source, content, role: "user", **)
    Riffer::Rig::Stores::MessageEntry.new(
      message: {role:, content:, source:, **}.compact,
      recorded_at: Time.new(2026, 1, 2, 9, 30).utc.iso8601(3)
    )
  end

  def text(*entries) = Lyre::Review::Text.of(Lyre::Review::Text.messages(entries))

  def used(arguments, **result)
    call = Riffer::Messages::Assistant::ToolCall.new(call_id: "1", name: "notes__find", arguments:)
    tool = {role: "tool", tool_call_id: "1", name: "notes__find"}
    text(
      entry("model", nil, **Riffer::Messages::Assistant.new(tool_calls: [call]).to_h),
      *(entry("tool", result.fetch(:content, "secret"), **tool, **result.except(:content)) if result.any?)
    )
  end

  describe ".messages" do
    it "leaves out what was carried over or withdrawn, and lines" do
      entries = [
        entry("owner", "Carried", carried: true),
        entry("owner", "Withdrawn", ref: "1"),
        Lyre::State::Withdrawal.new(ref: "1", recorded_at: ""),
        Lyre::State::Line.new(text: "Noted", recorded_at: ""),
        entry("owner", "Kept", ref: "1")
      ]

      assert_equal(["Kept"], Lyre::Review::Text.messages(entries).map { |message| message.fetch(:content) })
    end
  end

  describe ".of" do
    it "has the owner's own words, the model's and a job's with their time, and nothing of Lyre's" do
      entries = [
        entry("lyre", "You are Lyre", role: "system"),
        entry("job", "Brief me"),
        entry("model", nil, **Riffer::Messages::Assistant.new(" Good morning. ").to_h),
        entry("owner", "In reply to: Hi. Thanks", said: "Thanks")
      ]

      assert_equal(
        "[2026-01-02 09:30] Scheduled job: Brief me\n" \
          "[2026-01-02 09:30] Lyre: Good morning.\n" \
          "[2026-01-02 09:30] Owner: Thanks",
        text(*entries)
      )
    end

    it "leaves out the images that a tool returned" do
      images = entry("tool", "[Images]", attachments: [{kind: "photo", sha256: nil}])

      assert_equal("[2026-01-02 09:30] Owner: Look", text(entry("owner", "Look"), images))
    end

    it "has a word in place of an attachment" do
      message = entry(
        "owner",
        "[Fri 09:30] Mine [voice message]",
        said: "Mine",
        attachments: [{kind: "voice", sha256: nil}]
      )

      assert_equal("[2026-01-02 09:30] Owner: Mine [voice message]", text(message))
    end

    it "has a tool call with its arguments and the size of its result, but not the result" do
      assert_equal(
        "[2026-01-02 09:30] Lyre used the tool notes__find (query: \"tea\", limit: 2): worked, 6 characters",
        used("{\"query\":\"tea\",\"limit\":2}", content: "secret")
      )
    end

    it "leaves out the calls that remember something, because a small model copies their refused quotes" do
      call = Riffer::Messages::Assistant::ToolCall.new(call_id: "1", name: "remember", arguments: "{}")

      assert_empty(text(entry("model", nil, **Riffer::Messages::Assistant.new(tool_calls: [call]).to_h)))
    end

    it "cuts each long argument" do
      line = used(JSON.generate(a: "x" * 600, b: 1), content: "")

      assert_includes(line, "(a: \"#{"x" * 499}…, b: 1)")
    end

    it "shows arguments that are no JSON object as they are, but cut" do
      shown = ["[1]", "{oops", "x" * 501].map { |arguments| used(arguments, content: "")[/find (.*): worked/, 1] }

      assert_equal(["[1]", "{oops", "#{"x" * 500}…"], shown)
    end

    {
      "stopped" => [{}, {error: "secret", error_type: "cancelled"}, {error: "secret", error_type: "interrupted"}],
      "refused" => [{error: "secret", error_type: "validation_error"}, {error: "secret", error_type: "unknown_tool"}],
      "failed" => [{error: "secret", error_type: "timeout_error"}],
      "cut, 60 characters" => [{content: "secret\n[Cut: these are the first 100 of 200 characters. Ask]"}]
    }.each do |outcome, results|
      it "says that a call was #{outcome}, without its result" do
        endings = results.map { |result| used("{}", **result).split("find ").last }

        assert_equal(["(): #{outcome}"], endings.uniq)
      end
    end
  end

  describe ".halves" do
    it "refuses a text that is short already, because then something else is wrong" do
      assert_raises_with_message(Lyre::Review::Text::TooLong, "a part of 499 characters") do
        Lyre::Review::Text.halves("a" * 499)
      end
    end

    it "splits before the message at the middle" do
      lines = ["[1] #{"a" * 300}", "[2] #{"b" * 200}", "[3] #{"c" * 300}"]

      assert_equal([lines.first, "\n#{lines.drop(1).join("\n")}"], Lyre::Review::Text.halves(lines.join("\n")))
    end

    it "splits a single long message in the middle" do
      assert_equal(["a" * 300] * 2, Lyre::Review::Text.halves("a" * 600))
    end
  end
end
