# frozen_string_literal: true

module Lyre::Extensions::Persona
  def self.load(profile, _settings)
    text, problems = Lyre::TextFile.read(profile.persona_path, profile.persona_label)
    [Lyre::Extensions::Loaded.new({"persona" => text}) { |_mcp, _episode| call(text) }, problems]
  end

  def self.call(text)
    Riffer::Rig.extension("persona") do |rig|
      rig.prompt(:persona) { text }
    end
  end
end
