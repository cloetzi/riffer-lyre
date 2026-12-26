# frozen_string_literal: true

require "test_helper"
require "support/profile_folder"

describe Lyre::Extensions::Skills do
  describe ".load" do
    let(:folder) { ProfileFolder.new }

    after { folder.remove }

    def load = Lyre::Extensions::Skills.load(Lyre::Profile.new(folder.path), {})

    it "returns the problems of the skills" do
      folder.write_skill("weekly", name: "weekly-plan")

      assert_equal(["example/skills: Skill directory 'weekly' does not match name 'weekly-plan'"], load.last)
    end

    it "builds the extension from the skills that it read" do
      folder.write_skill("greet")
      loaded, problems = load
      registrar = loaded.build(Lyre::Extensions::Mcp.call([], []), nil).trial({})

      assert_equal(
        [["greet"], ["greet"], []],
        [loaded.contents.fetch("skills").keys, registrar.skill_sources.fetch(0).call.list_skills.map(&:name), problems]
      )
    end
  end

  describe ".call" do
    it "names the extension skills" do
      assert_equal("skills", Lyre::Extensions::Skills.call(Lyre::Skills.new({})).name)
    end

    it "gives the agent the given skills" do
      skills = Lyre::Skills.new({})
      registrar = Lyre::Extensions::Skills.call(skills).trial({})

      assert_same(skills, registrar.skill_sources.fetch(0).call)
    end
  end
end
