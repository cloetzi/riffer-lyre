# frozen_string_literal: true

require "lyre"

skills, problems = Lyre::Skills.load(Lyre::Profile.new(ARGV.fetch(0)).skills_dir, "skills")
puts(problems)
skills.list_skills.each { |skill| puts("#{skill.name}: #{skill.description}") }
