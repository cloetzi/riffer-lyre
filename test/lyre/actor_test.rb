# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/mcp_test_server"
require "support/recorded_output"

describe Lyre::Actor do
  let(:folder) { ConversationFolder.new }
  let(:output) { RecordedOutput.new }
  let(:log) { [] }
  let(:begun) { Queue.new }
  let(:go_on) { Queue.new }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def with_actor(folder: self.folder(), output: self.output(), **)
    folder.open do |conversation|
      actor = Lyre::Actor.new(conversation, output:, log: -> (line) { log << line }, **)
      begin
        yield(actor)
      ensure
        actor.close
      end
    end
  end

  def answer_when_told_to_go_on(*answers)
    provider = Riffer::Providers::Mock.new(responses: answers.map { |content| {content:} })
    began = begun
    continue = go_on
    provider.define_singleton_method(:execute_stream) do |params, events|
      events << Riffer::StreamEvents::TextDelta.new("Let me see. ")
      began << true
      continue.pop
      super(params, events)
    end

    ScriptedProvider.register { provider }
    provider
  end

  def fail_once(error, answer)
    provider = Riffer::Providers::Mock.new(responses: [{}, {content: answer}])
    failures = [error]
    provider.define_singleton_method(:execute_stream) do |params, events|
      failures.empty? ? super(params, events) : raise(failures.shift)
    end

    ScriptedProvider.register { provider }
    provider
  end

  def blocked_output(&then_do)
    blocked = RecordedOutput.new
    began = begun
    continue = go_on
    blocked.define_singleton_method(:text) do |_piece|
      began << true
      continue.pop
      then_do&.call
    end

    blocked
  end

  def wait_until_begun = begun.pop(timeout: RecordedOutput::WAIT_SECONDS)

  describe "#post" do
    it "refuses a message after closing" do
      ScriptedProvider.answer_with({content: "Hello."})
      actor = with_actor(&:itself)

      assert_raises_with_message(ClosedQueueError, "the conversation is closed") { actor.post("Hello?") }
    end

    it "answers messages that arrive during a turn in order, as later turns" do
      answer_when_told_to_go_on("One.", "Two.", "Three.")
      with_actor do |actor|
        actor.post("First")
        wait_until_begun
        actor.post("Second")
        actor.post("Third")
        3.times { go_on << true }
        output.take(3)
      end

      assert_equal(%w[First One. Second Two. Third Three.], folder.said)
    end

    it "takes a message with bytes that are not valid text" do
      ScriptedProvider.answer_with({content: "Hello."})
      with_actor do |actor|
        actor.post("caf\xE9")
        output.take(1)
      end

      assert_equal(["caf\u{FFFD}", "Hello."], folder.said)
    end

    ["stop", " STOP!! ", "Stop."].each do |word|
      it "stops the model's answer on #{word.inspect} without passing it on" do
        answer_when_told_to_go_on("One.")
        lines = with_actor do |actor|
          actor.post("First")
          wait_until_begun
          actor.post(word)
          output.take(2)
        end

        assert_equal(
          [[[:text, "Let me see."], [:notice, "Stopped."]], ["First", "Let me see."]],
          [lines, folder.said]
        )
      end
    end

    it "stops a tool call" do
      events = Queue.new
      server = McpTestServer.modern { |mcp| McpTestServer.define_wait(mcp, events) }
      slow = ConversationFolder.new(mcp_url: server.url)
      ScriptedProvider.answer_with({tool_calls: [{name: "server__wait", arguments: {}}]}, {content: "Too late."})
      lines = with_actor(folder: slow) do |actor|
        actor.post("Wait")
        events.pop(timeout: RecordedOutput::WAIT_SECONDS)
        actor.post("stop")
        output.take(1)
      end

      assert_equal([[[:notice, "Stopped."]], []], [lines, output.rest])
    ensure
      events.close
      server.stop
      slow.remove
    end

    it "tells no failure of a turn that was stopped" do
      ScriptedProvider.answer_with({content: "One."})
      broken = blocked_output { raise IOError, "gone" }
      lines = with_actor(output: broken) do |actor|
        actor.post("First")
        wait_until_begun
        actor.post("stop")
        go_on << true
        broken.take(2)
      end

      assert_equal([[[:text, ""], [:notice, "Stopped."]], ["conversation room: IOError"]], [lines, log])
    end

    it "drops the waiting messages on stop and says how many" do
      answer_when_told_to_go_on("One.")
      lines = with_actor do |actor|
        actor.post("First")
        wait_until_begun
        actor.post("Second")
        actor.post("stop")
        actor.post("Third")
        actor.post("stop")
        output.take(2)
      end

      assert_equal([[:text, "Let me see."], [:notice, "Stopped. 2 waiting messages were dropped."]], lines)
    end

    it "ignores stop when nothing is running" do
      ScriptedProvider.answer_with({content: "Hello."})
      lines = with_actor do |actor|
        actor.post("stop")
        actor.post("Don't stop")
        output.take(1)
      end

      assert_equal([[[:text, "Hello."]], ["Don't stop", "Hello."]], [lines, folder.said])
    end

    it "says in one line that a turn failed and logs only the error's class" do
      ScriptedProvider.fail_after("", Riffer::Error.new("overloaded:\n  First"))
      lines = with_actor do |actor|
        actor.post("First")
        output.take(2)
      end

      assert_equal(
        [
          [:notice, "The answer failed: overloaded: First (send \"retry\" to try again)"],
          ["conversation room: Riffer::Error"]
        ],
        [lines.last, log]
      )
    end

    it "repeats the failed message on retry" do
      fail_once(Riffer::Error.new("overloaded"), "One.")
      lines = with_actor do |actor|
        actor.post("First")
        actor.post("Retry!")
        output.take(2)
      end

      assert_equal([[:text, "One."], %w[First First One.]], [lines.last, folder.said])
    end

    it "passes retry on to the model when the last turn did not fail" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      with_actor do |actor|
        actor.post("First")
        actor.post("retry")
        output.take(2)
      end

      assert_equal(%w[First One. retry Two.], folder.said)
    end

    it "says why an answer is not complete" do
      ScriptedProvider.answer_with({content: "It is", finish_reason: :length})
      lines = with_actor do |actor|
        actor.post("First")
        output.take(2)
      end

      assert_equal([:notice, "The answer is not complete: length"], lines.last)
    end

    it "goes on after the output failed" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      broken = RecordedOutput.new
      failures = 2
      %i[text notice].each do |name|
        broken.define_singleton_method(name) do |line|
          failures -= 1
          raise IOError, line if failures >= 0

          super(line)
        end
      end

      lines = with_actor(output: broken) do |actor|
        actor.post("First")
        actor.post("Second")
        broken.take(2)
      end

      assert_equal([[:text, "Two."], ["conversation room: IOError"] * 2], [lines.last, log])
    end

    it "continues the conversation after a restart in the middle of it" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      %w[First Second].each do |message|
        with_actor do |actor|
          actor.post(message)
          output.take(1)
        end
      end

      assert_equal(%w[First One. Second Two.], folder.said)
    end

    it "closes when idle and comes back with the next message" do
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      states = folder.open do |conversation|
        actor = Lyre::Actor.new(conversation, output:, log:, idle_seconds: 0.01)
        actor.post("First")
        output.take(1)
        sleep(0.01) while conversation.open?
        actor.post("Second")
        output.take(1)
        actor.close
        ConversationFolder.texts(provider.calls.last.fetch(:messages))
      end

      assert_equal(%w[First One. Second], states.last(3))
    end
  end

  describe "#stop" do
    it "says that there is nothing to stop" do
      ScriptedProvider.answer_with({content: "One."})

      assert_equal([false, []], [with_actor(&:stop), output.rest])
    end

    it "stops the turn and drops the waiting messages, and says so once" do
      answer_when_told_to_go_on("One.")
      stopped = with_actor do |actor|
        actor.post("First")
        wait_until_begun
        actor.post("Second")
        Array.new(2) { actor.stop }.tap { output.take(1) }
      end

      assert_equal([[true, false], [[:notice, "Stopped. 1 waiting message was dropped."]]], [stopped, output.rest])
    end
  end

  describe "#finish" do
    it "answers the waiting messages" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      with_actor do |actor|
        actor.post("First")
        actor.post("Second")
        actor.finish
      end

      assert_equal([%w[First One. Second Two.], [[:text, "One."], [:text, "Two."]]], [folder.said, output.rest])
    end

    it "takes no more messages" do
      ScriptedProvider.answer_with({content: "One."})

      assert_raises_with_message(ClosedQueueError, "the conversation is closed") do
        with_actor do |actor|
          actor.finish
          actor.post("First")
        end
      end
    end
  end

  describe "#close" do
    it "waits for the running turn and drops the waiting messages" do
      answer_when_told_to_go_on("One.")
      with_actor do |actor|
        actor.post("First")
        wait_until_begun
        actor.post("Second")
        closing = Thread.new { actor.close }
        sleep(0.01) until closing.stop?
        go_on << true
        closing.join
      end

      assert_equal(
        [[:text, "Let me see. One."], [:notice, "Closing. 1 waiting message was dropped."]],
        output.rest
      )
    end

    it "cancels a turn that takes too long, without a notice" do
      answer_when_told_to_go_on("One.")
      with_actor(close_seconds: 0.2) do |actor|
        actor.post("First")
        wait_until_begun
      end

      assert_equal([[:text, "Let me see."]], output.rest)
    end

    it "gives up on a turn that can't be cancelled" do
      ScriptedProvider.answer_with({content: "One."})
      stuck = blocked_output
      with_actor(output: stuck, close_seconds: 0.2, cancel_seconds: 0.2) do |actor|
        actor.post("First")
        wait_until_begun
      end

      assert_equal([[:text, ""]], stuck.rest)
    end
  end
end
