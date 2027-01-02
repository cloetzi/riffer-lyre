# frozen_string_literal: true

require "test_helper"
require "support/profile_folder"

describe Lyre::Extensions do
  let(:folder) { ProfileFolder.new }

  after { folder.remove }

  def load(*disabled) = Lyre::Extensions.load(Lyre::Profile.new(folder.path), {}, disabled:)

  describe ".load" do
    before do
      folder.delete("AGENTS.md")
      folder.write_skill("weekly", name: "weekly-plan")
    end

    it "reads no files of disabled extensions" do
      loaded, problems = load("persona", "skills", "recall")

      assert_equal(
        [%w[learned_skills mcp memory note reminders ruby_eval send_file forget], []],
        [loaded.keys, problems]
      )
    end

    it "returns the problems of all extensions together" do
      assert_equal(
        [
          "example/AGENTS.md: file is missing",
          "example/skills: Skill directory 'weekly' does not match name 'weekly-plan'"
        ],
        load.last
      )
    end
  end
end
