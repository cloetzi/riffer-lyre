# frozen_string_literal: true

module Lyre::Extensions::Skills
  def self.call(profile_dir)
    Riffer::Rig.extension("skills") do |rig|
      rig.skills { Riffer::Skills::FilesystemBackend.new(File.join(profile_dir, "skills")) }
    end
  end
end
