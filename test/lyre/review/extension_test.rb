# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"

describe Lyre::Review::Extension do
  let(:settings) { {} }
  let(:folder) { ConversationFolder.new(settings) }
  let(:draft) { Lyre::Review::Draft.new(folder.learned, "a") }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def first_call
    provider = ScriptedProvider.answer_with({content: "Done."})
    folder.open_agent do |agent|
      offered = Lyre::Extensions::Episode.new(
        id: "a",
        sessions: folder.sessions,
        learned: draft,
        note: nil,
        source: -> { "review" },
        tell: -> (_line) { }
      )
      agent.build_review(offered, Lyre::Review::Extension.call(draft)).ask("Look back")
    end

    provider.calls.first
  end

  def sections
    system = Riffer::Messages::Base.from_hash(first_call.fetch(:messages).first)
    Riffer::Rig::Runtime::SystemPrompt.sections(system.content)
  end

  describe "without memory" do
    let(:settings) { {"extensions" => {"disabled" => ["memory"]}} }

    it "can only write the note" do
      assert_equal(["write_note"], first_call.fetch(:tools).map(&:name))
    end
  end

  it "gives the instructions, and no persona" do
    assert_equal(%i[review environment], sections.keys)
  end

  it "gives the note on the parts before" do
    draft.write_note("It was about tea.")

    assert_includes(sections.fetch(:note), "It was about tea.")
  end
end
