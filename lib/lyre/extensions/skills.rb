# frozen_string_literal: true

module Lyre::Extensions::Skills
  def self.call(skills)
    Riffer::Rig.extension("skills") do |rig|
      rig.skills { skills }
    end
  end
end
