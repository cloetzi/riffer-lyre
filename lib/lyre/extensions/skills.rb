# frozen_string_literal: true

require "psych"

module Lyre::Extensions::Skills
  def self.problems(profile)
    backend(profile).list_skills
    []
  rescue ArgumentError, Psych::Exception, SystemCallError => e
    ["#{profile.skills_label}: #{e.message}"]
  end

  def self.call(profile)
    Riffer::Rig.extension("skills") do |rig|
      rig.skills { backend(profile) }
    end
  end

  def self.backend(profile) = Riffer::Skills::FilesystemBackend.new(profile.skills_dir)

  private_class_method :backend
end
