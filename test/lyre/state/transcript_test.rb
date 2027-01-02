# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/owner_prompt"
require "support/scripted_provider"

describe Lyre::State::Transcript do
  let(:recorded_at) { "2026-01-02T03:04:05.000Z" }
  let(:tool_runs) { [] }

  after { ScriptedProvider.unregister }

  def entry(message, recorded_at: self.recorded_at())
    Riffer::Rig::Stores::MessageEntry.new(message:, recorded_at:)
  end

  def runtime(**)
    runs = tool_runs
    tool = Class.new(Riffer::Tool)
    tool.identifier("clock")
    tool.description("Tells the time")
    tool.define_method(:call) do |context:|
      runs << context
      Riffer::Tools::Response.text("noon")
    end

    extension = Riffer::Rig.extension("test") { |rig| rig.tool(tool) }
    Riffer::Rig::Runtime.new("scripted/model", extensions: [extension], cwd: "/profile", **)
  end

  def restored(entries) = runtime(snapshot: Lyre::State::Transcript.snapshot("a", entries))

  def ask_about_time
    ScriptedProvider.answer_with({tool_calls: [{name: "clock", arguments: {}}]}, {content: "It is noon."})
    saved = []
    asked = runtime
    asked.on_message { |message| saved << entry(message.to_h) }
    asked.ask("What time is it?")
    saved
  end

  describe ".with_origin" do
    def origin(message, prompt = OwnerPrompt.build("Hi", ref: "$1"))
      Lyre::State::Transcript.with_origin(message, prompt).slice(:source, :ref, :said)
    end

    it "gives the model's answer to the model" do
      assert_equal({source: "model"}, origin(Riffer::Messages::Assistant.new("Hi")))
    end

    it "gives the result of a tool to the tool" do
      assert_equal({source: "tool"}, origin(Riffer::Messages::Tool.new("Hi", tool_call_id: "1", name: "clock")))
    end

    it "takes the source and the id from the prompt" do
      assert_equal({source: "owner", ref: "$1"}, origin(Riffer::Messages::User.new("Hi")))
    end

    it "takes the owner's own words from the prompt" do
      prompt = OwnerPrompt.build("[20:15] Hi", ref: "$1", said: "Hi")

      assert_equal(
        {source: "owner", ref: "$1", said: "Hi"},
        origin(Riffer::Messages::User.new("[20:15] Hi"), prompt)
      )
    end

    it "names the file, the kind and the type of an attachment, but not where it came from" do
      prompt = OwnerPrompt.build("Hi", attachments: [Attachments.photo(sha256: "abc"), Attachments.file("a.csv")])
      saved = Lyre::State::Transcript.with_origin(Riffer::Messages::User.new("Hi"), prompt)

      assert_equal(
        [
          {kind: "photo", media_type: "image/jpeg", sha256: "abc"},
          {kind: "file", media_type: "text/csv", sha256: nil, filename: "a.csv"}
        ],
        saved.fetch(:attachments)
      )
    end

    it "gives what a job asked to the job" do
      prompt = OwnerPrompt.build("Check the mail", source: "job", ref: nil)

      assert_equal({source: "job"}, origin(Riffer::Messages::User.new("Check the mail"), prompt))
    end

    it "does not take any other user message for the owner's words" do
      assert_equal({source: "lyre"}, origin(Riffer::Messages::User.new("The date is now Friday.")))
    end

    it "gives the system prompt to Lyre" do
      assert_equal({source: "lyre"}, origin(Riffer::Messages::System.new("Hi")))
    end
  end

  describe ".standing" do
    def said(text, ref) = entry({content: text, ref:})

    it "leaves out a withdrawn message, and keeps one with its id that came later" do
      withdrawal = Lyre::State::Withdrawal.new(ref: "$1", recorded_at:)
      others = [said("Second", "$2"), said("Third", nil), withdrawal, said("First", "$1")]

      assert_equal(others, Lyre::State::Transcript.standing([said("First", "$1"), *others]))
    end

    it "takes the names of the photos that are left out from the messages, and keeps the other ones" do
      photos = %w[a b].map { |sha256| {kind: "photo", media_type: "image/gif", sha256:} }
      left_out = Lyre::State::LeftOut.new(sha256: "a", recorded_at:)
      standing = Lyre::State::Transcript.standing([entry({content: "Look", attachments: photos}), left_out])

      assert_equal(["b"], Lyre::State::Transcript.photos_in(standing))
    end
  end

  describe ".snapshot" do
    it "continues the conversation with everything said before" do
      saved = ask_about_time
      ScriptedProvider.answer_with({content: "Yes."})
      continued = restored(saved)
      continued.ask("Sure?")
      said = continued.agent.session.messages.drop(1).map(&:content)

      assert_equal(["What time is it?", "", "noon", "It is noon.", "Sure?", "Yes."], said)
    end

    it "puts the system message before the carried ones" do
      messages = [{role: "user", content: "Hi"}, {role: "system", content: "You are Lyre."}]
      entries = messages.map { |message| entry(message) }

      assert_equal(messages.reverse, Lyre::State::Transcript.snapshot("a", entries).fetch(:messages))
    end

    it "lets no answer come first, because some models refuse that" do
      said = {role: "assistant", content: "Call the garage."}
      messages = Lyre::State::Transcript.snapshot("a", [entry(said)]).fetch(:messages)

      assert_equal([{role: "user", content: "(You wrote first.)"}, said], messages)
    end

    it "does not run a tool call again that a crash interrupted" do
      saved = ask_about_time.take_while { |entry| entry.message.fetch(:role).to_s != "tool" }
      ScriptedProvider.answer_with({content: "I don't know."})
      continued = restored(saved)
      continued.ask("And now?")
      result = continued.agent.session.messages.grep(Riffer::Messages::Tool).first

      assert_equal([1, :interrupted], [tool_runs.length, result.error_type])
    end
  end

  describe ".last_at" do
    it "is the time of the owner's last message, whatever Lyre, the model or a job said since" do
      episode = Lyre::State::Episode.new(id: "a", conversation: "room", previous: nil, fingerprint: nil, recorded_at:)
      line = Lyre::State::Line.new(text: "Stopped.", recorded_at: "2026-01-03T00:00:00.000Z")
      message = entry({role: "user", source: "owner"}, recorded_at: "2026-01-02T05:00:00.000Z")
      later = %w[model job].map { |source|
        entry({role: "assistant", source:}, recorded_at: "2026-01-02T06:00:00.000Z")
      }

      assert_equal(
        [Time.utc(2026, 1, 2, 3, 4, 5), Time.utc(2026, 1, 2, 5)],
        [[episode, line], [episode, message, *later, line]].map { |entries| Lyre::State::Transcript.last_at(entries) }
      )
    end
  end

  describe ".last_at with carried messages" do
    it "is the time that the episode began, because they are older" do
      episode = Lyre::State::Episode.new(id: "a", conversation: "room", previous: nil, fingerprint: nil, recorded_at:)
      carried = entry({role: "user", source: "owner", carried: true}, recorded_at: "2026-01-01T05:00:00.000Z")

      assert_equal(Time.utc(2026, 1, 2, 3, 4, 5), Lyre::State::Transcript.last_at([episode, carried]))
    end
  end

  describe ".messages_in" do
    it "leaves out everything but the messages" do
      message = entry({role: "user"})
      line = Lyre::State::Line.new(text: "Stopped.", recorded_at:)

      assert_equal([message], Lyre::State::Transcript.messages_in([line, message]))
    end
  end

  describe ".photos_in" do
    it "gives no other attachments" do
      sent = %w[photo file].map { |kind| {kind:, sha256: kind} }

      assert_equal(["photo"], Lyre::State::Transcript.photos_in([entry({content: "Look", attachments: sent})]))
    end
  end
end
