# frozen_string_literal: true

module Lyre::Extensions::Persona
  def self.call(text)
    Riffer::Rig.extension("persona") do |rig|
      rig.prompt(:persona) { text }
    end
  end
end
