# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/owner_prompt"
require "support/scripted_provider"
require "support/session_header"
require "tmpdir"

describe Lyre::State::Transcript do
  let(:dir) { Dir.mktmpdir }
  let(:sessions) { Lyre::State::Sessions.new(dir, Lyre::State::WriteLock.new(dir)) }
  let(:clock) { -> { Time.new(2026, 1, 2, 3, 4, 5.678r, "+01:00") } }
  let(:tool_runs) { [] }
  let(:prompt) { OwnerPrompt.build("What time is it?", ref: "$1") }

  after do
    ScriptedProvider.unregister
    FileUtils.remove_entry(dir)
  end

  def start(carried: [], previous: nil, **)
    started = runtime(**)
    Lyre::State::Transcript.start(started, sessions, conversation: "room", previous:, carried:, clock:)
    started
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
    Lyre::State::Transcript.record(built, sessions, prompt: -> { prompt }, clock:)
    built
  end

  def restored(id, **) = runtime(snapshot: Lyre::State::Transcript.snapshot(id, sessions.read(id)), **)

  def messages(id)
    sessions.read(id).grep(Riffer::Rig::Stores::MessageEntry).map(&:message)
  end

  def ask_about_time
    ScriptedProvider.answer_with({tool_calls: [{name: "clock", arguments: {}}]}, {content: "It is noon."})
    first = start
    first.ask("What time is it?")
    first.id
  end

  def cut_before_tool_result(id)
    path = File.join(dir, "#{id}.jsonl")
    lines = File.readlines(path)
    File.write(path, lines.take_while { |line| !line.include?("\"role\":\"tool\"") }.join)
  end

  describe ".start" do
    before { ScriptedProvider.answer_with }

    it "names the session, its conversation and the episode before it" do
      header, episode = sessions.read(start(previous: "a").id)

      assert_equal(
        [header.id, "/profile", "scripted/model", "room", "a"],
        [episode.id, header.cwd, header.model, episode.conversation, episode.previous]
      )
    end

    it "saves the carried messages with the time they were written" do
      carried = Riffer::Rig::Stores::MessageEntry.new(
        message: {role: "user", content: "Hi", source: "owner", carried: true},
        recorded_at: "2026-01-01T00:00:00.000Z"
      )

      assert_equal([carried], sessions.read(start(carried: [carried]).id).drop(2))
    end
  end

  describe ".record" do
    it "saves who wrote each message" do
      id = ask_about_time

      assert_equal(%w[lyre owner model tool model], messages(id).map { |message| message.fetch(:source) })
    end

    it "saves what a job asked as the words of the job" do
      ScriptedProvider.answer_with({content: "No mail."})
      asking = Riffer::Rig::Runtime.new("scripted/model")
      sessions.append(asking.id, SessionHeader.build(id: asking.id))
      job = OwnerPrompt.build("Check the mail", source: "job", ref: nil)
      Lyre::State::Transcript.record(asking, sessions, prompt: -> { job }, clock:)
      asking.ask("Check the mail")

      assert_equal(%w[lyre job model], messages(asking.id).map { |message| message.fetch(:source) })
    end

    it "saves the id of the message and the owner's own words with it" do
      ScriptedProvider.answer_with({content: "Noon."})
      asking = Riffer::Rig::Runtime.new("scripted/model")
      sessions.append(asking.id, SessionHeader.build(id: asking.id))
      timed = OwnerPrompt.build("[20:15] Hi", ref: "$2", said: "Hi")
      Lyre::State::Transcript.record(asking, sessions, prompt: -> { timed }, clock:)
      asking.ask("[20:15] Hi")

      assert_equal(["owner", "$2", "Hi"], messages(asking.id).fetch(1).values_at(:source, :ref, :said))
    end

    it "saves when each message was written" do
      times = sessions.read(ask_about_time).drop(2).map(&:recorded_at)

      assert_equal(["2026-01-02T02:04:05.678Z"], times.uniq)
    end

    it "saves the question before the model answers" do
      ScriptedProvider.fail_after("It is", Riffer::Error.new("overloaded"))
      failing = start
      begin
        failing.ask("What time is it?")
      rescue Riffer::Error
        nil
      end

      assert_equal("What time is it?", messages(failing.id).last.fetch(:content))
    end

    it "does not take a changed context for the owner's words" do
      id = ask_about_time
      ScriptedProvider.answer_with({content: "Yes."})
      restored(id, place: "Bergen").ask("Sure?")
      changed = messages(id).find { |message| message[:context_update] }

      assert_equal(%w[user lyre], changed.values_at(:role, :source))
    end
  end

  describe ".standing" do
    def said(text, ref) = Riffer::Rig::Stores::MessageEntry.new(message: {content: text, ref:}, recorded_at: nil)

    it "leaves out a withdrawn message, and keeps one with its id that came later" do
      withdrawal = Lyre::State::Withdrawal.new(ref: "$1", recorded_at: "2026-01-02T03:04:05.000Z")
      others = [said("Second", "$2"), said("Third", nil), withdrawal, said("First", "$1")]

      assert_equal(others, Lyre::State::Transcript.standing([said("First", "$1"), *others]))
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

    it "puts the system message before the carried ones" do
      messages = [{role: "user", content: "Hi"}, {role: "system", content: "You are Lyre."}]
      entries = messages.map { |message| Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at: nil) }

      assert_equal(messages.reverse, Lyre::State::Transcript.snapshot("a", entries).fetch(:messages))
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

  describe ".last_at" do
    it "is the time of the last entry" do
      ScriptedProvider.answer_with

      assert_equal(clock.call.floor(3), Lyre::State::Transcript.last_at(sessions.read(start.id)))
    end
  end

  describe ".messages_in" do
    it "leaves out everything but the messages" do
      ScriptedProvider.answer_with

      assert_empty(Lyre::State::Transcript.messages_in(sessions.read(start.id)))
    end
  end
end
