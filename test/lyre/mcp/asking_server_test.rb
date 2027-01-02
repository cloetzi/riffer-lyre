# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::AskingServer do
  let(:calls) { [] }
  let(:asked) { [] }

  def result_of(outcome)
    called = calls
    server = Object.new
    server.define_singleton_method(:name) { "notes" }
    server.define_singleton_method(:call_tool) do |name, arguments, &stopped|
      called << [name, arguments, stopped.call]
      "the result"
    end

    Lyre::Mcp::AskingServer
      .new(
        server,
        identifier: "notes__delete",
        patterns: ["del*"],
        seconds: 5,
        approve: lambda { |_text, tool, _seconds|
          asked << tool
          outcome
        }
      )
      .call_tool("delete", {id: 7}) { :asked_the_flag }
  end

  describe "#call_tool" do
    it "passes the call on once it is allowed" do
      assert_equal(["the result", [["delete", {id: 7}, :asked_the_flag]]], [result_of(:allowed), calls])
    end

    it "gives no result when the turn was stopped" do
      assert_equal([nil, []], [result_of(:stopped), calls])
    end

    it "says which tool of which server it asks about, with the patterns that make it ask" do
      result_of(:allowed)

      tool = Lyre::Mcp::AskedTool.new(identifier: "notes__delete", server: "notes", name: "delete", patterns: ["del*"])

      assert_equal([tool], asked)
    end

    %i[refused timed_out overtaken unattended].each do |outcome|
      it "answers with an error when the call is #{outcome}, and doesn't pass it on" do
        text = Lyre::Mcp::AskingServer::ANSWERS.fetch(outcome)

        assert_equal(
          [{"content" => [{"type" => "text", "text" => text}], "isError" => true}, []],
          [result_of(outcome), calls]
        )
      end
    end
  end
end
