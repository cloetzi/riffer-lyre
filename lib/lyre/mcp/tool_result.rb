# frozen_string_literal: true

module Lyre::Mcp::ToolResult
  CUT = /^\[Cut: these are the first \d+ of \d+ characters\./
  OTHER_TYPES = %w[image audio resource resource_link].freeze

  LEFT_OUT_IMAGES = {
    broken: "that is broken or not JPEG, PNG, GIF or WebP",
    large: "larger than 20 MB",
    many: "more than the #{Lyre::Attachments::MOST} that the next message can carry"
  }.freeze

  def self.to_response(result, max_result:, keep: nil)
    content, structured = result.values_at("content", "structuredContent")
    unless content.is_a?(Array) || structured.is_a?(Hash)
      return Riffer::Tools::Response.error("The server's answer has no content.")
    end

    items = Array(content)
    text = items
      .filter_map { |item| item["text"] if item.is_a?(Hash) && item["type"] == "text" }
      .join("\n")
      .scrub
    objects = items.flat_map { |item| item.is_a?(Hash) ? [item] : [] }
    images, others = objects
      .reject { |item| item["type"] == "text" }
      .partition { |item| keep && item["type"] == "image" }
    left_out = others.map { |item| type_name(item["type"]) }
    # @type var outcomes: Array[Symbol]
    outcomes = keep ? images.map { |item| keep_image(item["data"], keep) } : []
    if text.empty? && structured.is_a?(Hash)
      text = JSON.generate(structured)
    elsif text.empty? && structured
      left_out += ["structured content"]
    end

    answer = (cut(text, max_result) + left_out_notice(left_out.tally) + image_notices(outcomes.tally)).join("\n")

    result["isError"] ? Riffer::Tools::Response.error(answer) : Riffer::Tools::Response.text(answer)
  rescue JSON::GeneratorError
    Riffer::Tools::Response.error("The server's structured answer can't be written as JSON.")
  end

  def self.keep_image(data, keep)
    return :broken unless data.is_a?(String)

    bytes = data.unpack1("m0").to_s
    return :large if bytes.bytesize > Lyre::Attachments::MAX_BYTES

    media_type = Lyre::PhotoType.of(bytes)
    return :broken unless media_type

    keep.call(Riffer::Messages::User::FilePart.new(media_type:, bytes:)) ? :kept : :many
  rescue ArgumentError
    :broken
  end

  private_class_method :keep_image

  def self.image_notices(counts)
    counts.map do |outcome, count|
      images = "#{count} #{count == 1 ? "image" : "images"}"
      next "[#{images} from this call, in the next message.]" if outcome == :kept

      "[Left out: #{images} #{LEFT_OUT_IMAGES.fetch(outcome)}]"
    end
  end

  private_class_method :image_notices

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
