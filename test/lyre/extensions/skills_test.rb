# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

describe Lyre::Extensions::Skills do
  def skills_backend(extension)
    registrar = extension.trial({})

    assert_instance_of(Riffer::Rig::Registrar, registrar)
    registrar.skill_sources.fetch(0).call
  end

  def write_skill(profile_dir, description)
    skill = File.join(profile_dir, "skills", "greet")
    FileUtils.mkdir_p(skill)
    File.write(
      File.join(skill, "SKILL.md"),
      <<~SKILL_MD
        ---
        name: greet
        description: #{description}
        ---
        Say hello.
      SKILL_MD
    )
  end

  describe ".call" do
    it "names the extension skills" do
      Dir.mktmpdir do |dir|
        assert_equal("skills", Lyre::Extensions::Skills.call(File.join(dir, "skills")).name)
      end
    end

    it "lists no skills when the profile has no skills folder" do
      Dir.mktmpdir do |dir|
        assert_empty(skills_backend(Lyre::Extensions::Skills.call(File.join(dir, "skills"))).list_skills)
      end
    end

    it "lists the skills in the profile's skills folder" do
      Dir.mktmpdir do |dir|
        write_skill(dir, "Greet the user")
        backend = skills_backend(Lyre::Extensions::Skills.call(File.join(dir, "skills")))

        assert_equal(["greet"], backend.list_skills.map(&:name))
      end
    end

    it "reads a skill with non-ASCII text when the locale is C" do
      Dir.mktmpdir do |dir|
        write_skill(dir, "Greet the user in a café")
        script = File.expand_path("../../support/print_skills.rb", __dir__)
        output, = Open3.capture2e({"LC_ALL" => "C"}, RbConfig.ruby, "-Ilib", script, dir)

        assert_equal("greet: Greet the user in a café\n", output)
      end
    end
  end
end
