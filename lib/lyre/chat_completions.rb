# frozen_string_literal: true

module Lyre::ChatCompletions
  # OpenRouter's provider is the only one in riffer 0.65 that speaks Chat Completions. From 0.72 on,
  # OpenAICompatible::ChatCompletionsAPI replaces it here: https://github.com/cloetzi/riffer-lyre/issues/82
  def self.provider(url:, key:, options:)
    provider = Class.new(Riffer::Providers::OpenRouter)
    build_params = provider.instance_method(:build_request_params)
    provider.define_method(:global_client) { nil }
    provider.define_method(:build_client) { Lyre::ChatCompletions.client(url:, key:) }
    provider.define_method(:default_reasoning_options) do |level|
      {reasoning_effort: level == :off ? "none" : level.to_s}
    end

    provider.define_method(:build_request_params) do |messages, model, params|
      build_params.bind_call(self, messages, model, params).merge(request_options: {extra_body: options})
    end

    provider
  end

  def self.client(url:, key:)
    OpenAI::Client.new(
      base_url: url,
      api_key: key.to_s,
      admin_api_key: nil,
      organization: nil,
      project: nil,
      log_level: :off,
      http_client: (without_proxy if URI(url).scheme == "http")
    )
  end

  def self.without_proxy
    OpenAI::NetHTTPClient.new { |connection| connection.proxy_from_env = false }
  end

  private_class_method :without_proxy
end
