# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"

describe Lyre::Review::SkillExtension do
  let(:folder) { LearnedFolder.new }

  after { folder.remove }

  def section(profile_skills)
    draft = Lyre::Review::Draft.new(folder.learned, "a")
    episode = Lyre::Extensions::Episode.new(
      id: "a",
      sessions: folder.sessions,
      learned: draft,
      note: nil,
      offers: nil,
      source: -> { "review" },
      clock: -> { Time.at(0) },
      forgetting: nil,
      tell: -> (_line) { },
      ask: -> (_text, _yes) { },
      approve: Lyre::Mcp::AskingServer::NOBODY,
      show: nil
    )
    registrar = Lyre::Review::SkillExtension.call(draft, episode, profile_skills:, auto: false).trial({})
    registrar.prompts.fetch(:skill).call(nil)
  end

  it "names no skills when there are none" do
    refute_includes(section([]), "Skills that exist")
  end

  it "names the skills of the profile and the learned ones" do
    folder.add(Lyre::State::Learned.skill("plan"), "Steps")

    assert_includes(section(["greet"]), "Skills that exist: greet, plan")
  end
end
