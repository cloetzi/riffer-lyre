# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/scripted_provider"
require "tmpdir"

describe Lyre::State::Transcript do
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { Lyre::State::Sessions.new(dir) }
  let(:clock) { -> { Time.new(2026, 1, 2, 3, 4, 5.678r, "+01:00") } }
  let(:tool_runs) { [] }

  after do
    ScriptedProvider.unregister
    FileUtils.remove_entry(dir)
  end

  def runtime(place: "Oslo", **)
    runs = tool_runs
    tool = Class.new(Riffer::Tool)
    tool.identifier("clock")
    tool.description("Tells the time")
    tool.define_method(:call) do |context:|
      runs << context
      Riffer::Tools::Response.text("noon")
    end

    extension = Riffer::Rig.extension("test") do |rig|
      rig.tool(tool)
      rig.prompt(:place) { place }
    end

    built = Riffer::Rig::Runtime.new("scripted/model", extensions: [extension], cwd: "/profile", **)
    Lyre::State::Transcript.record(built, sessions, clock:)
    built
  end

  def restored(id, **) = runtime(snapshot: Lyre::State::Transcript.snapshot(sessions, id), **)

  def messages(id)
    sessions.read(id).grep(Riffer::Rig::Stores::MessageEntry).map(&:message)
  end

  def ask_about_time
    ScriptedProvider.answer_with({tool_calls: [{name: "clock", arguments: {}}]}, {content: "It is noon."})
    first = runtime
    first.ask("What time is it?")
    first.id
  end

  def cut_before_tool_result(id)
    path = File.join(dir, "#{id}.jsonl")
    lines = File.readlines(path)
    File.write(path, lines.take_while { |line| !line.include?("\"role\":\"tool\"") }.join)
  end

  describe ".record" do
    it "saves nothing before the first message" do
      ScriptedProvider.answer_with
      runtime

      assert_empty(sessions.list)
    end

    it "saves who wrote each message" do
      id = ask_about_time

      assert_equal(%w[lyre owner model tool model], messages(id).map { |message| message.fetch(:source) })
    end

    it "saves when each message was written" do
      times = sessions.read(ask_about_time).drop(1).map(&:recorded_at)

      assert_equal(["2026-01-02T02:04:05.678Z"], times.uniq)
    end

    it "saves the question before the model answers" do
      ScriptedProvider.fail_after("It is", Riffer::Error.new("overloaded"))
      failing = runtime
      begin
        failing.ask("What time is it?")
      rescue Riffer::Error
        nil
      end

      assert_equal("What time is it?", messages(failing.id).last.fetch(:content))
    end

    it "names the session in one header, also after a restart" do
      id = ask_about_time
      ScriptedProvider.answer_with({content: "Yes."})
      restored(id).ask("Sure?")
      headers = sessions.read(id).grep(Riffer::Rig::Stores::Header)

      assert_equal(
        [[id, "/profile", "scripted/model"]],
        headers.map { |header| [header.id, header.cwd, header.model] }
      )
    end

    it "does not take a changed context for the owner's words" do
      id = ask_about_time
      ScriptedProvider.answer_with({content: "Yes."})
      restored(id, place: "Bergen").ask("Sure?")
      changed = messages(id).find { |message| message[:context_update] }

      assert_equal(%w[user lyre], changed.values_at(:role, :source))
    end
  end

  describe ".snapshot" do
    it "continues the conversation with everything said before" do
      id = ask_about_time
      ScriptedProvider.answer_with({content: "Yes."})
      continued = restored(id)
      continued.ask("Sure?")
      said = continued.agent.session.messages.drop(1).map(&:content)

      assert_equal(["What time is it?", "", "noon", "It is noon.", "Sure?", "Yes."], said)
    end

    it "does not run a tool call again that a crash interrupted" do
      id = ask_about_time
      cut_before_tool_result(id)
      ScriptedProvider.answer_with({content: "I don't know."})
      continued = restored(id)
      continued.ask("And now?")
      result = continued.agent.session.messages.grep(Riffer::Messages::Tool).first

      assert_equal([1, :interrupted], [tool_runs.length, result.error_type])
    end
  end
end
