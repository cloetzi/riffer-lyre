# frozen_string_literal: true

module Lyre::Extensions::Skills
  def self.load(profile, _settings)
    skills, problems = Lyre::Skills.load(profile.skills_dir, profile.skills_label)
    [Lyre::Extensions::Loaded.new({"skills" => skills.texts}) { |_mcp, _episode| call(skills) }, problems]
  end

  def self.call(skills)
    Riffer::Rig.extension("skills") do |rig|
      rig.skills { skills }
    end
  end
end
