# frozen_string_literal: true

module Lyre::Providers
  ENDPOINT_VARIABLES = %w[OPENAI_BASE_URL ANTHROPIC_BASE_URL AZURE_OPENAI_ENDPOINT OPENAI_CUSTOM_HEADERS].freeze

  def self.prepare(providers, models, env:)
    problems = endpoint_problems(env)
    raise Lyre::Invalid, problems if problems.any?

    register(providers)
    names = models.map { |model| model.name.split("/").fetch(0) }.uniq
    problems = names.flat_map { |name| provider_problems(name, providers, env) }
    raise Lyre::Invalid, problems if problems.any?
  end

  def self.endpoint_problems(env)
    (ENDPOINT_VARIABLES & env.keys).map do |name|
      "#{name} is set; unset it, because the environment may not decide where conversations are sent"
    end
  end

  private_class_method :endpoint_problems

  def self.register(providers)
    providers.each do |provider|
      provider_class = Lyre::ChatCompletions.provider(
        url: provider.url,
        key: provider.key,
        options: provider.options
      )
      Riffer::Providers::Repository.register(provider.name) { provider_class }
    end
  end

  private_class_method :register

  def self.provider_problems(name, providers, env)
    return [] if providers.map(&:name).include?(name)

    outcome = Riffer::Rig::Credentials.install(
      name,
      host: Riffer::Rig::Hosts::Null.new,
      env: Riffer::Rig::Env.new(env),
      auth_path: File::NULL,
      settings_path: File::NULL
    )
    outcome.is_a?(String) && (return [outcome])
    return gem_problems(name) if outcome.missing.empty?

    ["model provider \"#{name}\" has no #{outcome.missing.join(", ")} in the environment"]
  end

  private_class_method :provider_problems

  def self.gem_problems(name)
    [name].filter_map { |known| Riffer::Providers::Repository.find(known) }.each(&:new)
    []
  rescue Riffer::Helpers::Dependencies::LoadError => e
    [e.message]
  end

  private_class_method :gem_problems
end
