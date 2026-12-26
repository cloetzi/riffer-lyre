# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "support/profile_folder"

describe Lyre::Extensions::Skills do
  let(:folder) { ProfileFolder.new }
  let(:profile) { Lyre::Profile.new(folder.path) }

  after { folder.remove }

  def skills_backend(extension)
    registrar = extension.trial({})

    assert_instance_of(Riffer::Rig::Registrar, registrar)
    registrar.skill_sources.fetch(0).call
  end

  def problems = Lyre::Extensions::Skills.problems(profile)

  describe ".problems" do
    it "returns no problems without a skills folder" do
      assert_empty(problems)
    end

    it "returns the problem when a skill has no front matter" do
      folder.write("skills/greet/SKILL.md", "Say hello.")

      assert_equal(["example/skills: missing YAML frontmatter (expected --- delimiters)"], problems)
    end

    it "returns the problem when a skill is in a folder with another name" do
      folder.write_skill("weekly", name: "weekly-plan")

      assert_equal(["example/skills: Skill directory 'weekly' does not match name 'weekly-plan'"], problems)
    end

    it "returns the problem when a skill is not UTF-8" do
      folder.write_skill("greet", description: "caf\xE9")

      assert_equal(["example/skills: invalid byte sequence in UTF-8"], problems)
    end

    it "returns the problem when the front matter is not YAML" do
      folder.write_skill("greet", description: "[")

      assert_match(%r{\Aexample/skills: .+ at line \d+ column \d+\z}, problems.join("\n"))
    end

    it "returns the problem when a skill can't be read" do
      skip("root can read every file") if Process.uid.zero?

      folder.write_skill("greet")
      File.chmod(0o000, File.join(profile.skills_dir, "greet", "SKILL.md"))

      assert_match(%r{\Aexample/skills: Permission denied}, problems.join("\n"))
    end
  end

  describe ".call" do
    it "names the extension skills" do
      assert_equal("skills", Lyre::Extensions::Skills.call(profile).name)
    end

    it "lists no skills when the profile has no skills folder" do
      assert_empty(skills_backend(Lyre::Extensions::Skills.call(profile)).list_skills)
    end

    it "lists the skills in the profile's skills folder" do
      folder.write_skill("greet")

      assert_equal(["greet"], skills_backend(Lyre::Extensions::Skills.call(profile)).list_skills.map(&:name))
    end

    it "reads a skill with non-ASCII text when the locale is C" do
      folder.write_skill("greet", description: "Greet the user in a café")
      script = File.expand_path("../../support/print_skills.rb", __dir__)
      output, = Open3.capture2e({"LC_ALL" => "C"}, RbConfig.ruby, "-Ilib", script, folder.path)

      assert_equal("greet: Greet the user in a café\n", output)
    end
  end
end
