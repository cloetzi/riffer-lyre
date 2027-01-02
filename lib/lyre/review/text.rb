# frozen_string_literal: true

require "json"

module Lyre::Review::Text
  extend self

  class TooLong < StandardError
  end

  MAX_ARGUMENT = 500
  SHORTEST_PART = 500
  TIME_FORMAT = "%Y-%m-%d %H:%M"
  SPEAKERS = {"owner" => "Owner", "model" => "Lyre", "job" => "Scheduled job"}.freeze
  OWN_TOOLS = [
    Lyre::Forgetting::Tool::NAME,
    Lyre::Reminders::Tool::NAME,
    Lyre::Extensions::Recall::TOOL_NAME
  ].freeze
  STOPPED = %i[cancelled interrupted].freeze
  REFUSED = %i[validation_error unknown_tool tool_not_loaded].freeze

  def messages(entries)
    Lyre::State::Transcript
      .messages_in(Lyre::State::Transcript.standing(entries))
      .map { |entry| {**entry.message, at: entry.recorded_at} }
      .reject { |message| message[:carried] }
  end

  def of(messages)
    results = messages
      .select { |message| message.fetch(:source) == "tool" }
      .to_h { |message| [message.fetch(:tool_call_id), message] }
    messages.flat_map { |message| lines(message, results) }.join("\n")
  end

  def tools_used?(messages)
    messages.any? { |message| calls_in(message).any? { |call| !OWN_TOOLS.include?(call.name) } }
  end

  def halves(text)
    raise TooLong, "a part of #{text.length} characters" if text.length < SHORTEST_PART

    middle = text.length / 2
    cut = text.rindex("\n[", middle) || 0
    cut = middle if cut.zero?
    [text[0, cut].to_s, text[cut..].to_s]
  end

  private

  def lines(message, results)
    source = message.fetch(:source)
    return [] unless SPEAKERS.key?(source)

    at = Time.new(message.fetch(:at)).localtime.strftime(TIME_FORMAT)
    said = Riffer::Messages::Base.from_hash(message.except(:at))
    used = calls_in(message).map { |call| "[#{at}] #{call_line(call, results[call.call_id])}" }
    text = Lyre::Placeholder.add_saved(message[:said] || said.content, message).strip
    [("[#{at}] #{SPEAKERS.fetch(source)}: #{text}" unless text.empty?), *used].compact
  end

  def calls_in(message)
    said = Riffer::Messages::Base.from_hash(message.except(:at))
    return [] unless said.is_a?(Riffer::Messages::Assistant)

    said.tool_calls.reject { |call| call.name == Lyre::Memory::Tool::NAME }
  end

  def call_line(call, result)
    "Lyre used the tool #{call.name} #{arguments(call.arguments)}: #{outcome(result)}"
  end

  def arguments(json)
    values = JSON.parse(json)
    return cut(json) unless values.is_a?(Hash)

    "(#{values.map { |name, value| "#{name}: #{cut(JSON.generate(value))}" }.join(", ")})"
  rescue JSON::ParserError
    cut(json)
  end

  def cut(text) = text.length > MAX_ARGUMENT ? "#{text[0, MAX_ARGUMENT]}…" : text

  def outcome(result)
    return "stopped" unless result

    type = result[:error_type]&.to_sym
    return "stopped" if STOPPED.include?(type)
    return "refused" if REFUSED.include?(type)
    return "failed" if type

    content = result.fetch(:content)
    "#{Lyre::Mcp::ToolResult.cut?(content) ? "cut" : "worked"}, #{content.length} characters"
  end
end
