# frozen_string_literal: true

require "test_helper"
require "support/chat_endpoint"
require "support/conversation_folder"
require "support/mcp_test_server"
require "support/recorded_output"

describe Lyre::Conversation do
  let(:folder) { ConversationFolder.new }
  let(:output) { RecordedOutput.new }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def turn(conversation, text, stopped: -> { false }) = conversation.turn(text, output, stopped:)

  def ask(*texts) = folder.open { |conversation| texts.map { |text| turn(conversation, text) } }

  def later(hours, seconds = 0) = folder.now += (hours * 3600) + seconds

  def in_episodes
    folder.episodes.map do |messages|
      ConversationFolder.texts(messages.reject { |message| message.fetch(:source) == "lyre" })
    end
  end

  def notices = output.rest.filter_map { |kind, line| line if kind == :notice }

  def with_tool
    server = McpTestServer.modern do |mcp|
      mcp.define_tool(name: "clock", description: "Tells the time", input_schema: {type: "object"}) do
        MCP::Tool::Response.new([{type: "text", text: "noon"}])
      end
    end

    with_clock = ConversationFolder.new(mcp_url: server.url)
    yield(with_clock)
  ensure
    with_clock&.remove
    server.stop
  end

  def contents(call) = ConversationFolder.texts(call.fetch(:messages).drop(1))

  describe "#turn" do
    it "passes on any other failure of the model" do
      ScriptedProvider.follow(Riffer::Error.new("overloaded"))

      assert_raises_with_message(Riffer::Error, "overloaded") { ask("First") }
    end

    it "saves the message and the answer" do
      ScriptedProvider.answer_with({content: "It is noon."})
      folder.open { |conversation| turn(conversation, "What time is it?") }

      assert_equal(["What time is it?", "It is noon."], folder.said)
    end

    it "continues the saved conversation" do
      ScriptedProvider.answer_with({content: "It is noon."})
      folder.open { |conversation| turn(conversation, "What time is it?") }
      provider = ScriptedProvider.answer_with({content: "Yes."})
      folder.open { |conversation| turn(conversation, "Sure?") }

      assert_equal(["What time is it?", "It is noon.", "Sure?"], contents(provider.calls.first))
    end

    it "stays in the episode up to the quiet hours, also after a restart" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."}, {content: "Three."})
      ask("First")
      later(4)
      ask("Second")
      later(4)
      ask("Third")

      assert_equal([%w[First One. Second Two. Third Three.]], in_episodes)
    end

    it "starts an episode after the quiet hours with the last messages, and marks them" do
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      folder.open do |conversation|
        turn(conversation, "First")
        later(4, 1)
        turn(conversation, "Second")
      end

      marks = folder.episodes.last.filter_map { |message| message[:carried] unless message[:role] == "system" }

      assert_equal(
        [[%w[First One.], %w[First One. Second Two.]], %w[First One. Second], [true, true]],
        [in_episodes, contents(provider.calls.last), marks]
      )
    end

    it "starts an episode when a restart comes in the quiet hours" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      ask("First")
      later(4, 1)
      ask("Second")

      assert_equal([%w[First One.], %w[First One. Second Two.]], in_episodes)
    end

    it "continues an episode with carried messages after a restart" do
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."}, {content: "Three."})
      ask("First")
      later(5)
      ask("Second")
      ask("Third")
      roles = provider.calls.last.fetch(:messages).map { |message| message.fetch(:role) }

      assert_equal(
        [%w[First One. Second Two. Third], %i[system user assistant user assistant user]],
        [contents(provider.calls.last), roles]
      )
    end

    it "carries what was said over a turn with tool calls, but not the calls" do
      with_tool do |with_clock|
        call = {content: "Let me see.", tool_calls: [{name: "server__clock", arguments: {}}]}
        provider = ScriptedProvider.answer_with(call, {content: "Noon."}, {content: "Yes."})
        with_clock.open do |conversation|
          turn(conversation, "What time is it?")
          with_clock.now += 5 * 3600
          turn(conversation, "Sure?")
        end

        sent = provider.calls.last.fetch(:messages)

        assert_equal(
          [["What time is it?", "Let me see.\n\nNoon.", "Sure?"], false],
          [contents(provider.calls.last), sent.any? { |message| message.key?(:tool_calls) }]
        )
      end
    end

    it "cancels a turn that was stopped before it began, after saving the message" do
      ScriptedProvider.answer_with({content: "It is noon."})
      reason = folder.open { |conversation| turn(conversation, "What time is it?", stopped: -> { true }) }

      assert_equal([:cancelled, "What time is it?"], [reason, folder.said.first])
    end

    it "does not repeat a message whose turn ran a tool, because the tool would run again" do
      with_tool do |with_clock|
        call = {tool_calls: [{name: "server__clock", arguments: {}}]}
        provider = ScriptedProvider.follow(call, Riffer::Error.new("prompt is too long"), {content: "Noon."})
        reasons = with_clock.open do |conversation|
          [turn(conversation, "What time is it?"), turn(conversation, "Well?")]
        end

        assert_equal(
          [%i[context_window completed], ["What time is it?\n\nWell?"], 3],
          [reasons, contents(provider.calls.last), provider.calls.size]
        )
      end
    end

    it "starts an episode and repeats the message when the context is full" do
      provider = ScriptedProvider.answer_with(
        {content: "One."},
        {content: "Tw", finish_reason: :context_window},
        {content: "Two."}
      )
      reasons = ask("First", "Second")

      assert_equal(
        [%i[completed completed], %w[First One. Second], [Lyre::Conversation::TOO_LONG]],
        [reasons, contents(provider.calls.last), notices]
      )
    end

    it "starts an episode and repeats the message when the model refuses it as too long" do
      provider = ScriptedProvider.follow({content: "One."}, Riffer::Error.new("prompt is too long"), {content: "Two."})
      ask("First", "Second")

      assert_equal(
        [%w[First One. Second], [%w[First One. Second], %w[First One. Second Two.]]],
        [contents(provider.calls.last), in_episodes]
      )
    end

    it "starts an episode when an endpoint of the profile refuses the message as too long" do
      refusal = ChatEndpoint.failure(400, "request (259 tokens) exceeds the available context size (256 tokens)")
      endpoint = ChatEndpoint.new(ChatEndpoint.text("One."), refusal, ChatEndpoint.text("Two."))
      provider = {"url" => endpoint.url, "insecure_http" => true}
      local = ConversationFolder.new({"model" => "local/model", "providers" => {"local" => provider}})
      local.open { |conversation| %w[First Second].each { |text| turn(conversation, text) } }

      assert_equal([2, %w[First One. Second Second Two.]], [local.episodes.size, local.said])
    ensure
      local.remove
      endpoint.stop
    end

    it "carries nothing over when the repeated message does not fit either" do
      full = Riffer::Error.new("prompt is too long")
      provider = ScriptedProvider.follow({content: "One."}, full, full, {content: "Three."})
      reasons = ask("First", "Second", "Third")
      told = [Lyre::Conversation::TOO_LONG, Lyre::Conversation::STILL_TOO_LONG]

      assert_equal(
        [%i[completed context_window completed], ["Third"], told],
        [reasons, contents(provider.calls.last), notices]
      )
    end
  end

  describe "#cancel" do
    it "does nothing before the first turn" do
      ScriptedProvider.answer_with({content: "Hello."})

      assert_nil(folder.open(&:cancel))
    end
  end

  describe "#close" do
    it "lets the next turn continue the conversation" do
      provider = ScriptedProvider.answer_with({content: "It is noon."}, {content: "Yes."})
      open = folder.open do |conversation|
        turn(conversation, "What time is it?")
        conversation.close
        [conversation.open?, turn(conversation, "Sure?"), conversation.open?]
      end

      assert_equal(
        [[false, :completed, true], ["What time is it?", "It is noon.", "Sure?"]],
        [open, contents(provider.calls.last)]
      )
    end
  end
end
