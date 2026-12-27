# frozen_string_literal: true

module Lyre::Review::SkillExtension
  INSTRUCTIONS = File.read(File.join(__dir__.to_s, "skill_instructions.md"), encoding: Encoding::UTF_8)

  def self.call(draft, episode, profile_skills:, auto:)
    names = profile_skills | draft.skill_names
    Riffer::Rig.extension("review_skill") do |rig|
      rig.prompt(:skill) {
        [INSTRUCTIONS, ("Skills that exist: #{names.join(", ")}" if names.any?)].compact.join("\n")
      }
      rig.tool(Lyre::Review::SkillTool.build(draft, episode, profile_skills:, auto:))
    end
  end
end
