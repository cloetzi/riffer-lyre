# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/conversation_folder"
require "support/fake_channel"
require "support/mcp_test_server"
require "tmpdir"

describe "texts that nobody asked for" do
  let(:dir) { Dir.mktmpdir }
  let(:folder) { ConversationFolder.new }
  let(:path) { File.join(dir, "matrix.jsonl") }
  let(:as_it_was_sent) { File.join(dir, "as_it_was_sent.jsonl") }
  let(:brief) { ["!home", "Rain at noon."] }

  before { ScriptedProvider.answer_with({content: "Hello."}, {content: "Rain at noon."}) }

  after do
    ScriptedProvider.unregister
    folder.remove
    FileUtils.remove_entry(dir)
  end

  def serve(channel, journal_path: path)
    log = -> (_line) { }
    folder.open_agent do |agent|
      journal = Lyre::State::Journal.new(journal_path, Lyre::State::WriteLock.new(dir))
      clock = -> { Time.now }
      router = Lyre::Daemon::Router
        .new(
          channel,
          journal,
          allowed: ["@owner:example.org"],
          clock:,
          log:
        ) { |room, broken|
          Lyre::Actor.new(
            folder.conversation(agent, id: room),
            attachments: folder.attachments(room),
            background: folder.background,
            log:,
            broken:
          )
        }
      router.start(broken: -> (_problem) { })
      yield(router)
    ensure
      router.close
    end
  end

  def ask_for_brief(router) = router.run("brief-1", "What is the weather?", source: "job")

  it "sends the answer of a turn that no message started" do
    channel = FakeChannel.new
    sent = serve(channel) do |router|
      channel.say("Hello")
      ask_for_brief(router)
      channel.take(2)
    end

    assert_equal([["!home", "Hello."], brief], sent)
  end

  it "sends it after a restart that was not sent before, behind the answer that waited" do
    unreachable = FakeChannel.new.tap { |channel| channel.refuse(100) }
    serve(unreachable) do |router|
      unreachable.say("Hello")
      ask_for_brief(router)
      router.say("garage-1", "Call the garage.", job: "garage")
      sleep(0.01) until folder.said("!home").size == 5
    end

    channel = FakeChannel.new
    sent = serve(channel) do
      channel.move_to("s1")
      channel.take(3)
    end

    assert_equal([[["!home", "Hello."], brief, ["!home", "Call the garage."]], []], [sent, channel.rest])
  end

  it "sends it again with the same id when a crash came before Lyre knew that it was sent" do
    channel = FakeChannel.new
    from = path
    to = as_it_was_sent
    channel.define_singleton_method(:send_text) do |room, text, id:|
      FileUtils.cp(from, to)
      super(room, text, id:)
    end

    serve(channel) do |router|
      channel.say("Hello")
      channel.take(1)
      ask_for_brief(router)
      channel.take(1)
    end

    restarted = FakeChannel.new
    sent = serve(restarted, journal_path: to) do
      restarted.move_to("s1")
      restarted.take(1)
    end

    assert_equal([[brief], channel.ids.last(1), []], [sent, restarted.ids, restarted.rest])
  end

  describe "while Lyre waits for a yes" do
    let(:server) do
      McpTestServer.legacy do |mcp|
        mcp.define_tool(name: "delete", description: "Deletes", input_schema: {type: "object"}) do
          MCP::Tool::Response.new([{type: "text", text: "Deleted"}])
        end
      end
    end

    let(:folder) { ConversationFolder.new(mcp_url: server.url, ask: ["*"]) }
    let(:interrupted) { ["!home", Lyre::Actor::INTERRUPTED] }
    let(:reminder) { ["!home", "Call the garage."] }

    before { ScriptedProvider.answer_with({tool_calls: [{name: "server__delete", arguments: {}}]}) }

    after { server.stop }

    def remind_during_the_question(channel)
      serve(channel) do |router|
        channel.say("Delete it")
        channel.take(1)
        router.say("garage-1", "Call the garage.", job: "garage")
        channel.take(1)
      end
    end

    it "sends a reminder once, also when Lyre is restarted before the yes" do
      sent = remind_during_the_question(FakeChannel.new)
      restarted = FakeChannel.new
      after = serve(restarted) do
        restarted.move_to("s1")
        restarted.take(1)
      end

      assert_equal([[reminder], [interrupted], []], [sent, after, restarted.rest])
    end

    it "sends a reminder again with the same id when a crash came before Lyre knew that it was sent" do
      channel = FakeChannel.new
      from = path
      to = as_it_was_sent
      channel.define_singleton_method(:send_text) do |room, text, id:|
        FileUtils.cp(from, to) if text == "Call the garage."
        super(room, text, id:)
      end

      remind_during_the_question(channel)
      restarted = FakeChannel.new
      sent = serve(restarted, journal_path: to) do
        restarted.move_to("s1")
        restarted.take(2)
      end

      assert_equal([[reminder, interrupted], channel.ids.last], [sent, restarted.ids.first])
    end
  end
end
