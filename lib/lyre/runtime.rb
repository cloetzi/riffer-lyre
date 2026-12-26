# frozen_string_literal: true

module Lyre::Runtime
  AGENT_NAME = "Lyre"
  ENDPOINT_VARIABLES = %w[OPENAI_BASE_URL ANTHROPIC_BASE_URL AZURE_OPENAI_ENDPOINT OPENAI_CUSTOM_HEADERS].freeze
  SETTING_VARIABLES = %w[RIFFER_MODEL RIFFER_REASONING].freeze

  def self.build(config, cwd:, extensions:, host:, env:, snapshot: nil)
    problems = endpoint_problems(env) + disabled_problems(config, extensions)
    raise Lyre::Invalid, problems if problems.any?

    rig_env = Riffer::Rig::Env.new(env.except(*SETTING_VARIABLES))
    register_providers(config.providers)
    problems = install_credentials(config, rig_env)
    raise Lyre::Invalid, problems if problems.any?

    runtime = Riffer::Rig::Runtime.new(
      config.model,
      name: AGENT_NAME,
      cwd: cwd,
      extensions: extensions.reject { |extension| config.disabled_extensions.include?(extension.name) },
      reasoning: config.reasoning,
      max_steps: config.max_steps,
      model_options: model_options(config.model),
      host: host,
      env: rig_env,
      auth_path: File::NULL,
      settings_path: File::NULL,
      snapshot: snapshot
    )
    problems = extension_problems(runtime)
    return runtime if problems.empty?

    runtime.close
    raise Lyre::Invalid, problems
  rescue Riffer::ArgumentError, Riffer::Helpers::Dependencies::LoadError => e
    raise Lyre::Invalid, [e.message]
  end

  def self.endpoint_problems(env)
    (ENDPOINT_VARIABLES & env.keys).map do |name|
      "#{name} is set; unset it, because the environment may not decide where conversations are sent"
    end
  end

  private_class_method :endpoint_problems

  def self.disabled_problems(config, extensions)
    (config.disabled_extensions - extensions.map(&:name)).map do |name|
      "#{config.sources.fetch("extensions.disabled")}: \"extensions.disabled\" names an unknown extension \"#{name}\""
    end
  end

  private_class_method :disabled_problems

  def self.model_options(model)
    model.start_with?("anthropic/") ? {cache_control: {type: :ephemeral}} : {}
  end

  private_class_method :model_options

  def self.register_providers(providers)
    providers.each do |provider|
      provider_class = Lyre::ChatCompletions.provider(url: provider.url, key: provider.key)
      Riffer::Providers::Repository.register(provider.name) { provider_class }
    end
  end

  private_class_method :register_providers

  def self.install_credentials(config, rig_env)
    provider = config.model.split("/").fetch(0)
    return [] if config.providers.map(&:name).include?(provider)
    return ["unknown model provider \"#{provider}\""] unless Riffer::Providers::Repository.find(provider)

    outcome = Riffer::Rig::Credentials.install(
      provider,
      host: Riffer::Rig::Hosts::Null.new,
      env: rig_env,
      auth_path: File::NULL,
      settings_path: File::NULL
    )
    outcome.is_a?(String) && (return [outcome])
    return [] if outcome.missing.empty?

    ["model provider \"#{provider}\" has no #{outcome.missing.join(", ")} in the environment"]
  end

  private_class_method :install_credentials

  def self.extension_problems(runtime)
    runtime.errors.map { |failure| "extension \"#{failure.extension.name}\" failed: #{failure.error.message}" }
  end

  private_class_method :extension_problems
end
