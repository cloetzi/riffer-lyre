# frozen_string_literal: true

module Lyre::Extensions::Skills
  def self.call(skills_dir)
    Riffer::Rig.extension("skills") do |rig|
      rig.skills { Riffer::Skills::FilesystemBackend.new(skills_dir) }
    end
  end
end
