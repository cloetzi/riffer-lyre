# frozen_string_literal: true

require "json"
require "psych"

module Lyre::SkillText
  extend self

  def render(name, description, instructions)
    "---\nname: #{name}\ndescription: #{JSON.generate(description)}\n---\n\n#{instructions}"
  end

  def parse(name, text)
    skill, instructions = Riffer::Skills::Frontmatter.parse(text)
    [Riffer::Skills::Frontmatter.new(name:, description: skill.description), instructions]
  rescue Riffer::ArgumentError, Psych::Exception
    nil
  end
end
