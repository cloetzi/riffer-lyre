# frozen_string_literal: true

require "lyre"

registrar = Lyre::Extensions::Skills.call(Lyre::Profile.new(ARGV.fetch(0)).skills_dir).trial({})
backend = registrar.skill_sources.fetch(0).call
backend.list_skills.each { |skill| puts("#{skill.name}: #{skill.description}") }
