# frozen_string_literal: true

module Lyre::Mcp::ToolRules
  def self.decide(tool_name, allow: [], ask: [])
    return :ask if any_match?(ask, tool_name)
    return :allow if any_match?(allow, tool_name)

    :hide
  end

  def self.any_match?(patterns, tool_name)
    patterns.any? { |pattern| whole_name_regexp(pattern).match?(tool_name) }
  end

  private_class_method :any_match?

  def self.whole_name_regexp(pattern)
    literals = pattern.split("*", -1).map { |literal| Regexp.escape(literal) }
    /\A#{literals.join(".*")}\z/m
  end

  private_class_method :whole_name_regexp
end
