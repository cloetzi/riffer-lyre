# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/conversation_folder"
require "support/owner_prompt"
require "support/profile_folder"
require "support/recorded_output"
require "support/scripted_provider"
require "tmpdir"

describe Lyre::Conversations do
  let(:profile) { ProfileFolder.new }
  let(:dir) { Dir.mktmpdir }
  let(:output) { RecordedOutput.new }

  before { profile.write_settings("model" => "scripted/model") }

  after do
    ScriptedProvider.unregister
    profile.remove
    FileUtils.remove_entry(dir)
  end

  def open
    settled = Lyre::Profile.new(profile.path)
    clock = Lyre::CLI::Ask::CLOCK
    Lyre::State.open(dir, profile: settled) do |state|
      Lyre::Agent.open(settled, env: ScriptedProvider::ENVIRONMENT, clock:, allow_writable: true) do |agent|
        yield(Lyre::Conversations.new(agent, state, clock: -> { Time.now }, log: -> (_line) { }))
      end
    end
  end

  def say(conversations, text, turns, sends_files: false)
    background = conversations.background([])
    actor = conversations
      .start(
        "room",
        background:,
        on_turn: -> (_messages, stop_reason, _seconds, _approvals) { turns << stop_reason },
        broken: -> (_problem) { },
        close_seconds: 1,
        sends_files:
      ) { |_reference, _stopped| "" }
    actor.post(OwnerPrompt.build(text), output)
    output.wait_until_finished
    actor.close
  end

  it "starts a conversation that goes on from what was saved of it" do
    provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
    turns = []
    %w[First Second].each { |text| open { |conversations| say(conversations, text, turns) } }
    sent = provider.calls.last.fetch(:messages).drop(1)

    assert_equal([%w[First One. Second], %i[completed completed]], [ConversationFolder.texts(sent), turns])
  end

  it "lets the model send files only with a sandbox and where the chat takes them" do
    sandbox = {"sandbox" => {"address" => "127.0.0.1:1"}}
    offered = [[{}, true], [sandbox, false], [sandbox, true]].map do |settings, sends_files|
      profile.write_settings("model" => "scripted/model", **settings)
      provider = ScriptedProvider.answer_with({content: "One."})
      open { |conversations| say(conversations, "First", [], sends_files:) }
      provider.calls.last.fetch(:tools).map(&:name).include?("send_file")
    end

    assert_equal([false, false, true], offered)
  end

  it "carries the last messages of a conversation to where nothing is saved" do
    ScriptedProvider.answer_with({content: "One."})
    carried = open do |conversations|
      say(conversations, "First", [])
      conversations.carried("room").map { |entry| entry.message.fetch(:role) }
    end

    assert_equal(%w[user assistant], carried)
  end

  it "does the work of the sources given in the background" do
    ScriptedProvider.answer_with({content: "One."})
    asked = 0
    source = Object.new
    source.define_singleton_method(:due) do |_now|
      asked += 1
      []
    end

    open { |conversations| conversations.background([source]).run_due }

    assert_operator(asked, :>, 0)
  end
end
