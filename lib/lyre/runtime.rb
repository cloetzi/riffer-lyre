# frozen_string_literal: true

module Lyre::Runtime
  class Invalid < StandardError
  end

  AGENT_NAME = "Lyre"
  ENDPOINT_VARIABLES = %w[OPENAI_BASE_URL ANTHROPIC_BASE_URL AZURE_OPENAI_ENDPOINT].freeze
  SETTING_VARIABLES = %w[RIFFER_MODEL RIFFER_REASONING].freeze

  def self.build(config, profile_dir:, extensions:, host:, env:, snapshot: nil)
    problems = endpoint_problems(env) + disabled_problems(config, extensions)
    raise Invalid, problems.join("\n") if problems.any?

    rig_env = Riffer::Rig::Env.new(env.except(*SETTING_VARIABLES))
    install_credentials(config.model, rig_env)
    runtime = Riffer::Rig::Runtime.new(
      config.model,
      name: AGENT_NAME,
      cwd: profile_dir,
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
    refuse_broken_extensions(runtime)
    runtime
  rescue Riffer::ArgumentError, Riffer::Helpers::Dependencies::LoadError => e
    raise Invalid, e.message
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

  def self.install_credentials(model, rig_env)
    provider = model.split("/").fetch(0)
    raise Invalid, "unknown model provider \"#{provider}\"" unless Riffer::Providers::Repository.find(provider)

    outcome = Riffer::Rig::Credentials.install(
      provider,
      host: Riffer::Rig::Hosts::Null.new,
      env: rig_env,
      auth_path: File::NULL,
      settings_path: File::NULL
    )
    outcome.is_a?(String) && raise(Invalid, outcome)
    return if outcome.missing.empty?

    raise Invalid, "model provider \"#{provider}\" has no #{outcome.missing.join(", ")} in the environment"
  end

  private_class_method :install_credentials

  def self.refuse_broken_extensions(runtime)
    failures = runtime.errors
    return if failures.empty?

    runtime.close
    problems = failures.map { |failure| "extension \"#{failure.extension.name}\" failed: #{failure.error.message}" }
    raise Invalid, problems.join("\n")
  end

  private_class_method :refuse_broken_extensions
end
