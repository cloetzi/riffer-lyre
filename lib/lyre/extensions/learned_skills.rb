# frozen_string_literal: true

module Lyre::Extensions::LearnedSkills
  MARK = "You learned this one yourself."

  def self.load(_profile, settings)
    off = settings.dig("learning", "skills") == "off"
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      call(episode.learned) if episode && !off
    end

    [loaded, []]
  end

  def self.call(learned)
    skills = Lyre::Skills.new(kept(learned))
    Riffer::Rig.extension("learned_skills") do |rig|
      rig.skills { skills }
    end
  end

  def self.kept(learned)
    learned
      .skill_names
      .filter_map { |name|
        text = learned.entries(Lyre::State::Learned.skill(name)).first
        skill, instructions = Lyre::SkillText.parse(name, text.to_s)
        next unless skill && instructions

        description = "#{MARK} #{skill.description}"[0, Riffer::Skills::Frontmatter::MAX_DESCRIPTION_LENGTH].to_s
        [Riffer::Skills::Frontmatter.new(name:, description:), instructions]
      }
      .to_h
  end

  private_class_method :kept
end
