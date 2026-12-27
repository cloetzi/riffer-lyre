# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/mcp_test_server"
require "support/owner_prompt"
require "support/recorded_output"

describe Lyre::Review do
  let(:clock) { -> { Time.at(0) } }
  let(:settings) { {} }
  let(:folder) { ConversationFolder.new(settings) }
  let(:sessions) { folder.sessions }
  let(:learned) { folder.learned }
  let(:conversations) { folder.conversations }
  let(:user) { Lyre::State::Learned::USER }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def talk(*texts, first: [])
    ScriptedProvider.answer_with(*first, *texts.map { |text| {content: "You said: #{text}"} })
    folder.open do |conversation|
      texts.each { |text| conversation.turn([OwnerPrompt.build(text)], RecordedOutput.new, stopped: -> { false }) }
    end

    conversations.episodes("room").close("quiet")
  end

  def review
    folder.open_agent do |agent|
      found = Lyre::Review.new(conversations.unreviewed.first, conversations:, sessions:, learned:, agent:, clock:)
      yield(found) if block_given?
      found.run
    end
  end

  def use(name, **arguments) = {tool_calls: [{name:, arguments:}]}

  def remember(text, quote, file: "USER.md") = use("remember", action: "add", file:, text:, quote:)

  def note(text) = use("write_note", text:)

  def outcome
    found = folder.entries.grep(Lyre::State::Review).last
    found && [found.outcome, found.lines]
  end

  def notes = learned.entries(Lyre::State::Learned.note(sessions.latest_episode("room").id))

  def prompts(provider) = provider.calls.map { |call| ConversationFolder.texts(call.fetch(:messages)) }

  describe "#run" do
    it "does not ask the model about an episode with one message of the owner" do
      talk("I have a dog")
      provider = ScriptedProvider.answer_with
      review

      assert_equal([[], ["skipped", []]], [provider.calls, outcome])
    end

    it "saves the facts and the note as one change, and the lines for the owner" do
      talk("I have a dog", "It is called Rex")
      ScriptedProvider.answer_with(remember("Has a dog", "I have a dog"), note("About a dog."), {content: "Done."})
      review
      change = learned.changes.last

      assert_equal(
        [1, "review", ["Has a dog"], ["About a dog."], ["done", ["Noted: Has a dog"]], []],
        [learned.changes.size, change.source, learned.entries(user), notes, outcome, conversations.unreviewed]
      )
    end

    it "gives the model the conversation as text, and only the tools of a review" do
      talk("I have a dog", "It is called Rex")
      provider = ScriptedProvider.answer_with({content: "Done."})
      review
      said = prompts(provider).first.last.lines(chomp: true).first(2).map { |line| line[19..] }

      assert_equal(
        [%w[remember write_note], ["Owner: I have a dog", "Lyre: You said: I have a dog"]],
        [provider.calls.first.fetch(:tools).map(&:name), said]
      )
    end

    it "refuses a fact with a quote that nobody said" do
      talk("I have a dog", "It is called Rex")
      ScriptedProvider.answer_with(remember("Has a cat", "I have a cat too"), {content: "Done."})
      review

      assert_equal([[], ["done", []]], [learned.changes, outcome])
    end

    it "changes nothing when it was cancelled, also before it asked the model" do
      talk("I have a dog", "It is called Rex")
      ScriptedProvider.answer_with(remember("Has a dog", "I have a dog"), {content: "Done."})
      review(&:cancel)

      assert_equal([[], nil, 1], [learned.changes, outcome, conversations.unreviewed.size])
    end

    it "changes nothing when it was cancelled in the middle" do
      talk("I have a dog", "It is called Rex")
      provider = ScriptedProvider.answer_with(remember("Has a dog", "I have a dog"), {content: "Done."})
      review do |found|
        provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
          found.cancel if calls.size > 1
          super(params, events, **kwargs)
        end
      end

      assert_equal([[], nil], [learned.changes, outcome])
    end

    it "changes nothing when the model fails" do
      talk("I have a dog", "It is called Rex")
      ScriptedProvider.follow(remember("Has a dog", "I have a dog"), Riffer::Error.new("overloaded"))

      begin
        review
      rescue Riffer::Error => e
        failure = e.message
      end

      assert_equal(["overloaded", [], nil], [failure, learned.changes, outcome])
    end

    describe "with one step" do
      let(:settings) { {"max_steps" => 1} }

      it "fails, because the model does not finish" do
        talk("I have a dog", "It is called Rex")
        ScriptedProvider.answer_with(remember("Has a dog", "I have a dog"), {content: "Done."})

        assert_raises(Lyre::Review::Unfinished) { review }
      end
    end

    it "fails when a file changed in the meantime, so that it runs again with the new text" do
      talk("I have a dog", "It is called Rex")
      add = Lyre::State::Learned::Edit.new(file: user, before: nil, after: "Has a dog")
      provider = ScriptedProvider.answer_with(remember("Has a dog", "I have a dog"), {content: "Done."})
      store = learned
      provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
        store.change([add], source: "model", episode: nil, max_chars: 100) if calls.size > 1
        super(params, events, **kwargs)
      end

      assert_raises(Lyre::Review::Outdated) { review }
    end

    it "reads a long episode in parts, and gives each the note and the facts of those before" do
      talk("I have a dog #{"a" * 400}", "It is called Rex #{"b" * 400}")
      too_long = Riffer::Error.new("prompt is too long")
      provider = ScriptedProvider.follow(
        too_long,
        remember("Has a dog", "I have a dog"),
        note("About a dog."),
        {content: "Done."},
        note("About a dog called Rex."),
        {content: "Done."}
      )
      review
      system, part = prompts(provider).last(2).first.first(2)

      assert_equal(
        [[true, true, false, true], ["About a dog called Rex."], ["done", ["Noted: Has a dog"]]],
        [
          [
            system.include?("About a dog."),
            system.include?("- Has a dog"),
            part.include?("Owner: I have a dog"),
            part.include?("Owner: It is called Rex")
          ],
          notes,
          outcome
        ]
      )
    end

    it "only marks the episode when a crash came after the change was saved" do
      talk("I have a dog", "It is called Rex")
      add = Lyre::State::Learned::Edit.new(file: user, before: nil, after: "Has a dog")
      learned.change([add], source: "review", episode: sessions.latest_episode("room").id, max_chars: 100)
      provider = ScriptedProvider.answer_with
      review

      assert_equal([[], ["done", ["Noted: Has a dog"]]], [provider.calls, outcome])
    end
  end

  describe "#run with a skill" do
    let(:text) { Lyre::SkillText.render("plan", "Plans", "Steps") }

    def propose = use("propose_skill", quote: "Plan my week", name: "plan", description: "Plans", instructions: "Steps")

    def review_with_skill(tool: "calendar__list")
      talk("Plan my week", "Great, thanks", first: [use(tool)])
      ScriptedProvider.answer_with(propose, note("A plan."), {content: "Done."}).tap { review }
    end

    def kept = %w[offers/plan/SKILL.md skills/plan/SKILL.md].map { |file| learned.entries(file).first }

    def tools(provider) = provider.calls.first.fetch(:tools).map(&:name)

    def waiting = conversations.offers("room").waiting.map(&:name)

    it "has no tool for it when only Lyre's own tools were used" do
      assert_equal(%w[remember write_note], tools(review_with_skill(tool: "search_conversations")))
    end

    it "waits with the offer, as one change with the note" do
      review_with_skill

      assert_equal([["done", []], [text, nil], ["plan"], 1], [outcome, kept, waiting, learned.changes.size])
    end

    describe "with auto" do
      let(:settings) { {"learning" => {"skills" => "auto"}} }

      it "keeps it and says so in one line" do
        review_with_skill
        line = "Learned how to do \"plan\". See or undo it with lyre learned."

        assert_equal([["done", [line]], [nil, text], []], [outcome, kept, waiting])
      end
    end

    describe "with off" do
      let(:settings) { {"learning" => {"skills" => "off"}} }

      it "has no tool for it" do
        provider = review_with_skill

        assert_equal(
          [%w[remember write_note], [nil, nil], []],
          [tools(provider), kept, waiting]
        )
      end
    end
  end

  describe "#run after the owner had words deleted" do
    it "writes only the note again, so no fact is noted twice" do
      talk("I have a dog", "It is called Rex", "The code is 4711 4711")
      ScriptedProvider.answer_with(
        remember("Has a dog", "I have a dog"),
        note("The code is 4711 4711."),
        {content: "Done."}
      )
      review
      eraser = folder.eraser
      conversations.erased(eraser.erase(eraser.find(["4711 4711"])))
      ScriptedProvider.answer_with(remember("Owns a dog", "I have a dog"), note("About a dog."), {content: "Done."})
      review

      assert_equal([["Has a dog"], ["About a dog."]], [learned.entries(user), notes])
    end
  end

  describe "#give_up" do
    it "marks the episode as failed" do
      talk("I have a dog", "It is called Rex")
      folder.open_agent do |agent|
        Lyre::Review.new(conversations.unreviewed.first, conversations:, sessions:, learned:, agent:, clock:).give_up
      end

      assert_equal([["failed", []], []], [outcome, conversations.unreviewed])
    end
  end
end
