# frozen_string_literal: true

require "test_helper"
require "support/profile_folder"

describe Lyre::Instructions do
  let(:folder) { ProfileFolder.new }

  after { folder.remove }

  def load(*disabled) = Lyre::Instructions.load(Lyre::Profile.new(folder.path), disabled:)

  describe ".load" do
    it "loads neither the persona nor the skills when both extensions are disabled" do
      folder.delete("AGENTS.md")
      folder.write_skill("weekly", name: "weekly-plan")

      assert_equal([Lyre::Instructions::NONE, []], load("persona", "skills"))
    end

    it "returns the problems of the persona and the skills together" do
      folder.delete("AGENTS.md")
      folder.write("../AGENTS.md", "Parent instructions.")
      folder.write_skill("weekly", name: "weekly-plan")

      assert_equal(
        [
          "example/AGENTS.md: file is missing",
          "example/skills: Skill directory 'weekly' does not match name 'weekly-plan'"
        ],
        load.last
      )
    end

    it "returns the persona and the skills of the profile" do
      folder.write("AGENTS.md", "Be terse.")
      folder.write_skill("greet")
      instructions, problems = load

      assert_equal(
        ["Be terse.", ["greet"], []],
        [instructions.persona, instructions.skills.list_skills.map(&:name), problems]
      )
    end
  end
end
