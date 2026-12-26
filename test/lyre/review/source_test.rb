# frozen_string_literal: true

require "test_helper"
require "support/conversation_folder"
require "support/saved_episode"

describe Lyre::Review::Source do
  let(:folder) { ConversationFolder.new }

  before { ScriptedProvider.answer_with }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def source(agent)
    SavedEpisode.start(folder.sessions)
    conversations = folder.conversations
    conversations.episodes("room").close("quiet")
    Lyre::Review::Source.new(
      conversations:,
      sessions: folder.sessions,
      learned: folder.learned,
      agent:,
      clock: -> { Time.at(0) }
    )
  end

  describe "#due" do
    it "has one review for each closed episode without one" do
      assert_equal(["a"], folder.open_agent { |agent| source(agent).due(Time.at(0)).map(&:id) })
    end
  end

  describe "#next_at" do
    it "is nothing, because only the end of an episode brings a review" do
      assert_nil(folder.open_agent { |agent| source(agent).next_at })
    end
  end
end
