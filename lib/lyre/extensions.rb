# frozen_string_literal: true

module Lyre::Extensions
  ALL = {
    "persona" => Persona,
    "skills" => Skills,
    "learned_skills" => LearnedSkills,
    "mcp" => Mcp,
    "memory" => Memory,
    "note" => Note,
    "reminders" => Reminders,
    "recall" => Recall,
    "ruby_eval" => RubyEval,
    "send_file" => SendFile,
    "forget" => Forget
  }.freeze

  def self.load(profile, settings, disabled:)
    results = ALL.except(*disabled).transform_values { |extension| extension.load(profile, settings) }
    [results.transform_values(&:first), results.values.flat_map(&:last)]
  end
end
