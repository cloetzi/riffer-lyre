# frozen_string_literal: true

module Lyre::Instructions
  Loaded = Data.define(:persona, :skills)

  NONE = Loaded.new(persona: nil, skills: Lyre::Skills.new({}))

  def self.load(profile, disabled:)
    persona, persona_problems = load_persona(profile, disabled)
    skills, skill_problems = load_skills(profile, disabled)
    [Loaded.new(persona:, skills:), persona_problems + skill_problems]
  end

  def self.load_persona(profile, disabled)
    return [NONE.persona, []] if disabled.include?("persona")

    Lyre::TextFile.read(profile.persona_path, profile.persona_label)
  end

  private_class_method :load_persona

  def self.load_skills(profile, disabled)
    return [NONE.skills, []] if disabled.include?("skills")

    Lyre::Skills.load(profile.skills_dir, profile.skills_label)
  end

  private_class_method :load_skills
end
