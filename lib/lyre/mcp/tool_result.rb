# frozen_string_literal: true

module Lyre::Mcp::ToolResult
  def self.to_response(result, max_result:)
    content = result["content"]
    return Riffer::Tools::Response.error("The server's answer has no content.") unless content.is_a?(Array)

    texts = content.filter_map { |item| item["text"] if item.is_a?(Hash) && item["type"] == "text" }
    left_out = content.filter_map { |item| item["type"].to_s if item.is_a?(Hash) && item["type"] != "text" }
    left_out += ["structured content"] if texts.empty? && result["structuredContent"]
    answer = (cut(texts.join("\n"), max_result) + left_out_notice(left_out.tally)).join("\n")

    result["isError"] ? Riffer::Tools::Response.error(answer) : Riffer::Tools::Response.text(answer)
  end

  def self.cut(text, max_result)
    return [text].reject(&:empty?) if text.length <= max_result

    [text[0, max_result].to_s, "[Cut #{text.length - max_result} of #{text.length} characters]"]
  end

  private_class_method :cut

  def self.left_out_notice(counts)
    return [] if counts.empty?

    ["[Left out, because only text is supported: #{counts.map { |type, count| "#{count} #{type}" }.join(", ")}]"]
  end

  private_class_method :left_out_notice
end
