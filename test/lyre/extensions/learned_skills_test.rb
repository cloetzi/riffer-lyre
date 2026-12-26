# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/offered_episode"

describe Lyre::Extensions::LearnedSkills do
  let(:folder) { LearnedFolder.new }

  after { folder.remove }

  describe ".load" do
    def build(settings, episode)
      loaded, = Lyre::Extensions::LearnedSkills.load(nil, settings)
      loaded.build(Lyre::Extensions::Mcp.call([], []), episode)
    end

    def episode = OfferedEpisode.build(folder)

    it "builds nothing without an episode" do
      assert_nil(build({}, nil))
    end

    it "builds nothing when it is off" do
      assert_nil(build({"learning" => {"skills" => "off"}}, episode))
    end

    it "builds the extension otherwise" do
      assert_equal("learned_skills", build({"learning" => {"skills" => "auto"}}, episode).name)
    end
  end

  describe ".call" do
    def skills = Lyre::Extensions::LearnedSkills.call(folder.learned).trial({}).skill_sources.fetch(0).call

    def keep(name, text) = folder.add(Lyre::State::Learned.skill(name), text)

    it "leaves out one that can't be read, and an offered one" do
      keep("broken", "Just text")
      folder.add(Lyre::State::Learned.offer("plan"), Lyre::SkillText.render("plan", "Plans", "Steps"))

      assert_empty(skills.list_skills)
    end

    it "marks a kept one as learned, also when its description is as long as it can be" do
      keep("plan", Lyre::SkillText.render("plan", "Plans", "Steps"))
      keep("tea", Lyre::SkillText.render("tea", "a" * 1024, "Boil"))
      descriptions = skills.list_skills.map(&:description)

      assert_equal(
        ["You learned this one yourself. Plans", 1024, "Steps"],
        [descriptions.first, descriptions.last.length, skills.read_skill("plan")]
      )
    end
  end
end
