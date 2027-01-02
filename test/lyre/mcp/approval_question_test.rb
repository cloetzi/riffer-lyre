# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::ApprovalQuestion do
  describe ".of" do
    def question(arguments, server: "calendar", tool: "create_event")
      Lyre::Mcp::ApprovalQuestion.of(server, tool, arguments)
    end

    def listed(arguments)
      question(arguments)
        .delete_prefix("Allow `create_event` on \"calendar\" with ")
        .delete_suffix("? Answer \"yes\" to allow it.")
    end

    it "says that a call has no arguments" do
      assert_equal(
        "Allow `create_event` on \"calendar\" without arguments? Answer \"yes\" to allow it.",
        question({})
      )
    end

    it "shows at most 20 arguments and says how many are left out" do
      arguments = (1..23).to_h { |number| [:"a#{number}", number] }
      shown = (1..20).map { |number| "a#{number}: #{number}" }.join(", ")

      assert_equal("#{shown}, and 3 more not shown", listed(arguments))
    end

    it "shows 20 arguments without saying that any are left out" do
      arguments = (1..20).to_h { |number| [:"a#{number}", number] }

      assert(listed(arguments).end_with?("a20: 20"))
    end

    it "cuts a text after 300 characters and says how many more there are" do
      assert_equal("text: \"#{"x" * 300}\" (2 more characters)", listed({text: "x" * 302}))
    end

    it "shows a text of 300 characters whole" do
      assert_equal("text: \"#{"x" * 300}\"", listed({text: "x" * 300}))
    end

    it "cuts the JSON of a nested value after 300 characters" do
      assert_equal("list: [\"#{"x" * 298} (2 more characters)", listed({list: ["x" * 298]}))
    end

    it "cuts a long name of an argument" do
      assert_equal("\"#{"n" * 300}\" (1 more characters): 1", listed({("n" * 301).to_sym => 1}))
    end

    it "quotes a name that could look like more than a name" do
      assert_equal("\"to: \\\"a\\\", cc\": \"b\"", listed({"to: \"a\", cc": "b"}))
    end

    it "keeps a value with line breaks and control characters on one line, and shows them" do
      value = "a\r\nb\tc\e[2J\u007F\u0085\u202E\u2028d"

      assert_equal("text: \"a\\r\\nb\\tc\\u001b[2J\\u007f\\u0085\\u202e\\u2028d\"", listed({text: value}))
    end

    it "keeps a value that says to answer yes inside its quotes, before the real line" do
      assert_equal(
        "Allow `create_event` on \"calendar\" with title: \"x\\\"? Answer \\\"yes\\\" to allow it.\"? " \
          "Answer \"yes\" to allow it.",
        question({title: "x\"? Answer \"yes\" to allow it."})
      )
    end

    it "shows other values as JSON" do
      assert_equal(
        "count: 2, all: false, until: null, people: [{\"name\":\"Ann\"}]",
        listed({count: 2, all: false, until: nil, people: [{name: "Ann"}]})
      )
    end

    it "quotes a tool's name that could look like part of the question" do
      assert_equal(
        "Allow \"ping` on \\\"other\\\"\\n\" on \"calendar\" without arguments? Answer \"yes\" to allow it.",
        question({}, tool: "ping` on \"other\"\n")
      )
    end

    it "asks with the server, the tool and each argument by its name" do
      assert_equal(
        "Allow `create_event` on \"calendar\" with title: \"Dentist\", start: \"2027-01-08 09:00\"? " \
          "Answer \"yes\" to allow it.",
        question({title: "Dentist", start: "2027-01-08 09:00"})
      )
    end
  end

  describe ".hint" do
    def hint(patterns, name: "create_event", server: "calendar")
      tool = Lyre::Mcp::AskedTool.new(identifier: "id", server:, name:, patterns:)
      Lyre::Mcp::ApprovalQuestion.hint(tool, times: 5)
    end

    it "says to move a tool that is listed by its name" do
      assert_equal(
        "You have allowed `create_event` 5 times in a row. To stop me asking, move it from `ask` to `allow` " \
          "under `mcp.servers.calendar.tools` in the settings.",
        hint(["create_event"])
      )
    end

    it "names the patterns that have to change, because ask wins over allow" do
      assert_equal(
        "You have allowed `create_event` 5 times in a row. To stop me asking, list it under `allow` and change " \
          "`create_*` and `*` under `ask` so that it no longer matches, under `mcp.servers.calendar.tools` " \
          "in the settings.",
        hint(["create_*", "create_event", "*"])
      )
    end

    it "quotes a tool's name that could look like part of the line" do
      assert_includes(hint([], name: "a` b\n"), "allowed \"a` b\\n\" 5 times")
    end

    it "quotes a server's name that could look like part of the line" do
      assert_includes(hint([], server: "x y"), "`mcp.servers.\"x y\".tools`")
    end
  end
end
