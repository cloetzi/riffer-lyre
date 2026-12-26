# frozen_string_literal: true

require "test_helper"
require "support/forgetful_folder"
require "support/offered_episode"

describe Lyre::Forgetting::Tool do
  let(:forgetful) { ForgetfulFolder.new }
  let(:told) { [] }

  after { forgetful.remove }

  def forget(*words)
    forgetting = forgetful.forgetting
    episode = OfferedEpisode.build(forgetful.folder, forgetting:, told:)
    Lyre::Forgetting::Tool.build(episode, forgetting).new.call_with_validation(context: nil, words:)
  end

  it "tells the model why nothing can be deleted, and asks the owner nothing" do
    result = forget("my sister Ann")

    assert_equal(
      [true, "Nothing was deleted, because no message and nothing you noted has them.", []],
      [result.error?, result.content, told]
    )
  end

  it "asks the owner itself, and deletes nothing" do
    forgetful.learn("memory/USER.md", "Has a sister Ann")
    result = forget("a sister Ann")

    assert_equal(
      [true, ["Has a sister Ann"]],
      [result.content.include?(told.first), forgetful.folder.learned.entries("memory/USER.md")]
    )
  end
end
