# frozen_string_literal: true

module Lyre::Extensions::Persona
  def self.call(profile_dir)
    path = File.join(profile_dir, "AGENTS.md")
    text = File.file?(path) ? File.read(path, encoding: Encoding::UTF_8) : nil

    Riffer::Rig.extension("persona") do |rig|
      rig.prompt(:persona) { text }
    end
  end
end
