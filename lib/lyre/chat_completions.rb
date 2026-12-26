# frozen_string_literal: true

module Lyre::ChatCompletions
  def self.provider(url:, key:, options:)
    profile_options = options.transform_keys(&:to_sym)
    provider = Class.new(Riffer::Providers::OpenRouter)
    build_params = provider.instance_method(:build_request_params)

    provider.define_method(:fallback_client) { nil }
    provider.define_method(:build_client) { Lyre::ChatCompletions.client(url:, key:) }
    provider.define_method(:default_reasoning_options) do |level|
      {reasoning_effort: level == :off ? "none" : level.to_s}
    end

    provider.define_method(:build_request_params) do |request|
      build_params.bind_call(self, request).merge(profile_options) { |_key, _old, new| new }
    end

    provider
  end

  def self.client(url:, key:)
    Riffer::Providers::OpenAI::Client.new(
      api_key: key.to_s,
      base_url: url,
      label: "Lyre",
      connection: (without_proxy if URI(url).scheme == "http")
    )
  end

  def self.without_proxy
    Faraday
      .new(
        request: {
          open_timeout: Riffer::HTTP::Client::DEFAULT_OPEN_TIMEOUT,
          read_timeout: Riffer::HTTP::Client::DEFAULT_READ_TIMEOUT
        }
      ) { |connection| connection.proxy = nil }
  end

  private_class_method :without_proxy
end
