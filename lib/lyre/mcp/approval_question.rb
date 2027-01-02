# frozen_string_literal: true

module Lyre::Mcp::ApprovalQuestion
  extend self

  MAX_ARGUMENTS = 20
  MAX_LENGTH = 300
  PLAIN_NAME = /\A[\w.-]{1,#{MAX_LENGTH}}\z/
  PLAIN_PATTERN = /\A[\w.*-]{1,#{MAX_LENGTH}}\z/
  UNSEEN = Regexp.union(Lyre::Printable::HIDDEN, /[\u2028\u2029]/)

  def of(server_name, tool_name, arguments)
    asked = "#{quoted(tool_name)} on #{shown(server_name)} #{listed(arguments)}"
    visible("Allow #{asked}? Answer \"yes\" to allow it.")
  end

  def hint(tool, times:)
    name = quoted(tool.name)
    tools = "under `mcp.servers.#{label(tool.server)}.tools` in the settings"
    patterns = tool.patterns - [tool.name]
    change = if patterns.empty?
      "move it from `ask` to `allow` #{tools}"
    else
      listed = patterns.map { |pattern| quoted(pattern, PLAIN_PATTERN) }.join(" and ")
      "list it under `allow` and change #{listed} under `ask` so that it no longer matches, #{tools}"
    end

    visible("You have allowed #{name} #{times} times in a row. To stop me asking, #{change}.")
  end

  private

  def quoted(name, plain = PLAIN_NAME) = plain.match?(name) ? "`#{name}`" : shown(name)

  def visible(text) = text.gsub(UNSEEN) { |character| format("\\u%04x", character.ord) }

  def listed(arguments)
    return "without arguments" if arguments.empty?

    pairs = arguments.first(MAX_ARGUMENTS).map { |name, value| "#{label(name.to_s)}: #{shown(value)}" }
    left_out = arguments.size - pairs.size
    pairs << "and #{left_out} more not shown" if left_out.positive?
    "with #{pairs.join(", ")}"
  end

  def label(name) = PLAIN_NAME.match?(name) ? name : shown(name)

  def shown(value)
    text = value.is_a?(String) ? value : JSON.generate(value)
    kept = text[0, MAX_LENGTH].to_s
    written = value.is_a?(String) ? JSON.generate(kept) : kept
    cut = text.length - kept.length
    cut.positive? ? "#{written} (#{cut} more characters)" : written
  end
end
