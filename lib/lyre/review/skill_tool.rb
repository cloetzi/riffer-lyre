# frozen_string_literal: true

module Lyre::Review::SkillTool
  extend self

  NAME = "propose_skill"
  MAX_DESCRIPTION = 200
  MAX_INSTRUCTIONS = 6000
  DESCRIPTION = "Proposes to keep how something was done, so that Lyre does it the same way the next time. " \
    "One conversation can propose one skill."

  def build(draft, profile_skills:, auto:)
    tool = Class.new(Riffer::Tool)
    tool.identifier(NAME)
    tool.description(DESCRIPTION)
    tool.params do
      required(:name, :string, description: "Small letters, digits and hyphens, such as weekly-plan")
      required(
        :description,
        :string,
        description: "What it does and when to use it, in one sentence of at most #{MAX_DESCRIPTION} characters"
      )
      required(
        :instructions,
        :string,
        description: "The steps: which tools to call, in which order, with what, and what did not work"
      )
    end

    tool.define_method(:call) do |name:, description:, instructions:, **|
      # @type var name: String
      # @type var description: String
      # @type var instructions: String
      Lyre::Review::SkillTool.call(
        draft,
        name.strip,
        Lyre::OneLine.of(description).strip,
        instructions.strip,
        profile_skills:,
        auto:
      )
    end

    tool
  end

  def call(draft, name, description, instructions, profile_skills:, auto:)
    problem = problem_with(name, description, instructions) || taken(draft, name, profile_skills)
    return Riffer::Tools::Response.error(problem) if problem

    file = auto ? Lyre::State::Learned.skill(name) : Lyre::State::Learned.offer(name)
    draft.propose_skill(name, file, Lyre::SkillText.render(name, description, instructions))
    Riffer::Tools::Response.text("Proposed.")
  end

  private

  def problem_with(name, description, instructions)
    if !name.match?(Riffer::Skills::Frontmatter::NAME_PATTERN) ||
        name.length > Riffer::Skills::Frontmatter::MAX_NAME_LENGTH
      return "The name may have only small letters, digits and single hyphens, such as weekly-plan."
    end

    too_long("description", description, MAX_DESCRIPTION) || too_long("instructions", instructions, MAX_INSTRUCTIONS)
  end

  def too_long(field, text, limit)
    return "The #{field} may not be empty." if text.empty?

    "The #{field} has #{text.length} characters, and may have #{limit}. Shorten it." if text.length > limit
  end

  def taken(draft, name, profile_skills)
    return "The owner wrote a skill with the name #{name}. It can't be changed here." if profile_skills.include?(name)

    proposed = draft.proposed
    return "You proposed #{proposed} already, and a conversation can propose one skill." if proposed && proposed != name

    kept = draft.show_skill(name)
    return unless kept
    "There is a skill with this name. Call the tool again with the whole new version. This is the one now:\n\n#{kept}"
  end
end
