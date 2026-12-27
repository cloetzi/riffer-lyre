# frozen_string_literal: true

require "test_helper"
require "support/forgetful_folder"
require "support/offered_episode"

describe Lyre::Extensions::Forget do
  let(:forgetful) { ForgetfulFolder.new }

  after { forgetful.remove }

  def episode(forgetting) = OfferedEpisode.build(forgetful.folder, forgetting:)

  describe ".load" do
    def build(episode)
      loaded, = Lyre::Extensions::Forget.load(nil, {})
      loaded.build(Lyre::Extensions::Mcp.call([], []), episode)
    end

    it "builds nothing without an episode" do
      assert_nil(build(nil))
    end

    it "builds nothing for a review, which can't ask the owner" do
      assert_nil(build(episode(nil)))
    end

    it "builds the extension otherwise" do
      assert_equal("forget", build(episode(forgetful.forgetting)).name)
    end
  end

  describe ".call" do
    it "offers one tool, and says that nothing else deletes" do
      forgetting = forgetful.forgetting
      registrar = Lyre::Extensions::Forget.call(episode(forgetting), forgetting).trial({})

      assert_equal(
        [["forget"], true],
        [
          registrar.tools.keys,
          registrar.prompts.fetch(:forget).call(nil).include?("Only the tool \"forget\" can delete")
        ]
      )
    end
  end
end
