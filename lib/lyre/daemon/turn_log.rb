# frozen_string_literal: true

require "json"

class Lyre::Daemon::TurnLog
  def initialize(out, profile:, fingerprint:, channel:, model:)
    @out = out
    @profile = profile
    @fingerprint = fingerprint
    @channel = channel
    @model = model
  end

  def write(messages, stop_reason, seconds, approvals)
    line = JSON.generate(
      profile: @profile,
      fingerprint: @fingerprint,
      channel: @channel,
      role: @model.role,
      model: @model.name,
      steps: messages.count { |message| message.is_a?(Riffer::Messages::Assistant) },
      tools: known_tools(messages),
      approvals:,
      tokens: tokens(messages),
      seconds: seconds.round(3),
      stop_reason: stop_reason
    )
    @out.write("#{line}\n")
    @out.flush
  end

  private

  def tokens(messages)
    usages = messages.filter_map { |message| message.token_usage if message.is_a?(Riffer::Messages::Assistant) }
    return if usages.empty?

    usages.sum(Riffer::Providers::TokenUsage.new(input_tokens: 0, output_tokens: 0)).to_h
  end

  def known_tools(messages)
    messages.filter_map do |message|
      message.name if message.is_a?(Riffer::Messages::Tool) && message.error_type != :unknown_tool
    end
  end
end
