# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "support/profile_folder"

describe Lyre::Skills do
  let(:folder) { ProfileFolder.new }
  let(:dir) { File.join(folder.path, "skills") }

  after { folder.remove }

  def load_skills = Lyre::Skills.load(dir, "example/skills")

  def skills = load_skills.first

  def problems = load_skills.last

  describe ".load" do
    it "returns no skills and no problems without a skills folder" do
      assert_equal([[], []], [skills.list_skills, problems])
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
      File.chmod(0o000, File.join(dir, "greet", "SKILL.md"))

      assert_match(%r{\Aexample/skills: Permission denied}, problems.join("\n"))
    end

    it "returns no skills next to a problem" do
      folder.write_skill("weekly", name: "weekly-plan")

      assert_empty(skills.list_skills)
    end

    it "reads a skill with non-ASCII text when the locale is C" do
      folder.write_skill("greet", description: "Greet the user in a café")
      script = File.expand_path("../support/print_skills.rb", __dir__)
      output, = Open3.capture2e({"LC_ALL" => "C"}, RbConfig.ruby, "-Ilib", script, folder.path)

      assert_equal("greet: Greet the user in a café\n", output)
    end
  end

  describe "#list_skills" do
    it "lists the skills of the folder" do
      folder.write_skill("greet", description: "Greets")

      assert_equal([%w[greet Greets]], skills.list_skills.map { |skill| [skill.name, skill.description] })
    end
  end

  describe "#read_skill" do
    it "refuses a name that no skill has" do
      assert_raises_with_message(Riffer::ArgumentError, "Skill not found: 'greet'") { skills.read_skill("greet") }
    end

    it "returns the text from before an edit, because riffer reads a skill each time it is used" do
      folder.write_skill("greet", body: "Say hello.")
      loaded = skills
      folder.write_skill("greet", body: "Say goodbye.")

      assert_equal("Say hello.", loaded.read_skill("greet"))
    end
  end

  describe "#texts" do
    it "holds the front matter and the text of each skill" do
      folder.write("skills/greet/SKILL.md", "---\nname: greet\ndescription: Greets\nlicense: MIT\n---\nSay hello.")

      assert_equal({"greet" => ["Greets", "false", {license: "MIT"}.inspect, "Say hello."]}, skills.texts)
    end
  end
end
