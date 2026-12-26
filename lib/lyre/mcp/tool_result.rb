# frozen_string_literal: true

module Lyre::Mcp::ToolResult
  CUT = /^\[Cut: these are the first \d+ of \d+ characters\./
  OTHER_TYPES = %w[image audio resource resource_link].freeze

  def self.to_response(result, max_result:)
    content, structured = result.values_at("content", "structuredContent")
    unless content.is_a?(Array) || structured.is_a?(Hash)
      return Riffer::Tools::Response.error("The server's answer has no content.")
    end

    items = Array(content)
    text = items
      .filter_map { |item| item["text"] if item.is_a?(Hash) && item["type"] == "text" }
      .join("\n")
      .scrub
    left_out = items.filter_map { |item| type_name(item["type"]) if item.is_a?(Hash) && item["type"] != "text" }
    if text.empty? && structured.is_a?(Hash)
      text = JSON.generate(structured)
    elsif text.empty? && structured
      left_out += ["structured content"]
    end

    answer = (cut(text, max_result) + left_out_notice(left_out.tally)).join("\n")

    result["isError"] ? Riffer::Tools::Response.error(answer) : Riffer::Tools::Response.text(answer)
  rescue JSON::GeneratorError
    Riffer::Tools::Response.error("The server's structured answer can't be written as JSON.")
  end

  def self.cut?(answer) = answer.match?(CUT)

  def self.type_name(type)
    OTHER_TYPES.find { |known| known == type } || "unknown"
  end

  private_class_method :type_name

  def self.cut(text, max_result)
    return [text].reject(&:empty?) if text.length <= max_result

    [
      text[0, max_result].to_s,
      "[Cut: these are the first #{max_result} of #{text.length} characters. " \
        "To see the rest, ask for less or for a later part, if the tool allows it.]"
    ]
  end

  private_class_method :cut

  def self.left_out_notice(counts)
    return [] if counts.empty?

    ["[Left out, because only text is supported: #{counts.map { |type, count| "#{count} #{type}" }.join(", ")}]"]
  end

  private_class_method :left_out_notice
end
