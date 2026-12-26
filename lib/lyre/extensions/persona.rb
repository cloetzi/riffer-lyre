# frozen_string_literal: true

module Lyre::Extensions::Persona
  def self.problems(profile)
    _text, problems = read(profile)
    problems
  end

  def self.call(profile)
    text, = read(profile)

    Riffer::Rig.extension("persona") do |rig|
      rig.prompt(:persona) { text }
    end
  end

  def self.read(profile) = Lyre::TextFile.read(profile.persona_path, profile.persona_label)

  private_class_method :read
end
