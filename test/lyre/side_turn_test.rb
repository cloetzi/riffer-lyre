# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/saved_messages"

describe Lyre::SideTurn do
  let(:folder) { ConversationFolder.new }
  let(:reports) { [] }
  let(:ran) { [] }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def side_turn
    folder.open_agent do |agent|
      on_turn = lambda do |messages, stop_reason, seconds, _approvals|
        reports << [messages.map(&:role), stop_reason, seconds]
      end

      yield(
        Lyre::SideTurn
          .new(
            agent,
            sessions: folder.sessions,
            learned: folder.learned,
            clock: lambda {
              folder.now += 1
            },
            on_turn:,
            run_ruby: -> (code, _stopped) { ran << code }
          ) { |room|
            [SavedMessages.build("owner", "In #{room}")]
          }
      )
    end
  end

  describe "#call" do
    it "answers from the messages of the room, and saves nothing" do
      provider = ScriptedProvider.answer_with({content: "Rain at noon."})
      answer = side_turn { |turn| turn.call("!home", "What is on today?") }
      seen = provider.calls.first.fetch(:messages).last.fetch(:content)

      assert_equal(
        [[:completed, "Rain at noon."], "In !home\n\nWhat is on today?", []],
        [answer, seen, folder.sessions.list]
      )
    end

    it "runs Ruby with the function that it is given" do
      ScriptedProvider.answer_with({tool_calls: [{name: "ruby_eval", arguments: {code: "1"}}]}, {content: "One."})
      side_turn { |turn| turn.call("!home", "What is on today?") }

      assert_equal(["1"], ran)
    end

    it "can't learn about the owner" do
      arguments = {action: "add", file: "USER.md", quote: "In !home", text: "Is at home"}
      ScriptedProvider.answer_with({tool_calls: [{name: "remember", arguments:}]}, {content: "Rain."})
      side_turn { |turn| turn.call("!home", "What is on today?") }

      assert_empty(folder.learned.entries("memory/USER.md"))
    end

    it "reports the turn, also a failed one" do
      ScriptedProvider.follow({content: "Rain."}, Riffer::Error.new("overloaded"))
      side_turn { |turn| turn.call("!home", "One") }
      begin
        side_turn { |turn| turn.call("!home", "Two") }
      rescue Riffer::Error
        nil
      end

      assert_equal([[%i[system user assistant], :completed, 1.0], [%i[system user], :failed, 1.0]], reports)
    end
  end

  describe "#cancel" do
    it "stops a turn that has not begun yet" do
      ScriptedProvider.answer_with({content: "Rain at noon."})
      answer = side_turn do |turn|
        turn.cancel
        turn.call("!home", "What is on today?")
      end

      assert_equal([:cancelled, nil], answer)
    end

    it "stops a turn that waits for the model" do
      turns = Queue.new
      provider = Riffer::Providers::Mock.new(
        responses: [
          {tool_calls: [{name: "x", arguments: {}}]},
          {content: "Rain."}
        ]
      )
      provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
        turns.pop.cancel
        super(params, events, **kwargs)
      end

      ScriptedProvider.register { provider }
      answer = side_turn do |turn|
        turns << turn
        turn.call("!home", "What is on today?")
      end

      assert_equal([[:cancelled, nil], 1], [answer, provider.calls.size])
    end
  end
end
