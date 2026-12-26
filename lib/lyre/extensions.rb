# frozen_string_literal: true

module Lyre::Extensions
  ALL = {"persona" => Persona, "skills" => Skills, "mcp" => Mcp}.freeze

  def self.load(profile, disabled:)
    results = ALL.except(*disabled).transform_values { |extension| extension.load(profile) }
    [results.transform_values(&:first), results.values.flat_map(&:last)]
  end
end
