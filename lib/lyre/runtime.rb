# frozen_string_literal: true

module Lyre::Runtime
  AGENT_NAME = "Lyre"
  SETTING_VARIABLES = %w[RIFFER_MODEL RIFFER_REASONING].freeze

  def self.build(model, max_steps:, cwd:, extensions:, host:, env:, snapshot: nil)
    runtime = Riffer::Rig::Runtime.new(
      model.name,
      name: AGENT_NAME,
      cwd: cwd,
      extensions: extensions,
      reasoning: model.reasoning,
      max_steps: max_steps,
      model_options: model_options(model.name),
      host: host,
      env: Riffer::Rig::Env.new(env.except(*SETTING_VARIABLES)),
      auth_path: File::NULL,
      settings_path: File::NULL,
      snapshot: snapshot
    )
    problems = extension_problems(runtime)
    return runtime if problems.empty?

    runtime.close
    raise Lyre::Invalid, problems
  end

  def self.model_options(model)
    model.start_with?("anthropic/") ? {cache_control: {type: :ephemeral}} : {}
  end

  private_class_method :model_options

  def self.extension_problems(runtime)
    runtime.errors.map { |failure| "extension \"#{failure.extension.name}\" failed: #{failure.error.message}" }
  end

  private_class_method :extension_problems
end
