# frozen_string_literal: true

require "digest"
require "json"

class Lyre::Config
  Server = Data.define(:name, :url, :headers, :secrets, :allow, :ask, :timeout, :max_result)
  Channel = Data.define(:name, :homeserver, :user, :allowed, :store_key)
  Episodes = Data.define(:idle_hours, :carry_messages)
  Provider = Data.define(:name, :url, :key, :options)
  Written = Data.define(:settings, :sources, :instructions, :fingerprint)
  CheckResult = Data.define(:problems, :variables, :notes)

  DEFAULT_MAX_STEPS = 50
  DEFAULT_IDLE_HOURS = 4
  DEFAULT_CARRY_MESSAGES = 6
  DEFAULT_TIMEOUT = 60
  DEFAULT_MAX_RESULT = 50_000

  def self.load(profile, env:)
    written = read(profile)
    settings = written.settings
    env, file_problems = Lyre::Config::SecretFiles.fill(referenced_variables(settings) | provider_keys, env)
    raise Lyre::Invalid, file_problems if file_problems.any?

    servers, problems = resolve_servers(settings, env)
    providers, provider_problems = resolve_providers(settings, env)
    problems += provider_problems
    raise Lyre::Invalid, problems if problems.any?

    new(
      model: settings.fetch("model"),
      reasoning: settings["reasoning"],
      max_steps: settings.fetch("max_steps", DEFAULT_MAX_STEPS),
      episodes: episodes(settings),
      disabled_extensions: disabled_extensions(settings),
      servers: servers,
      channels: channels(settings),
      providers: providers,
      instructions: written.instructions,
      fingerprint: written.fingerprint,
      env: env
    )
  end

  def self.read(profile)
    merged, instructions, problems = validate(profile)
    raise Lyre::Invalid, problems if problems.any?

    Written.new(
      settings: merged.settings,
      sources: merged.sources,
      instructions: instructions,
      fingerprint: fingerprint_of(merged.settings, instructions)
    )
  end

  def self.check(profile)
    merged, _instructions, problems = validate(profile)
    return CheckResult.new(problems: problems, variables: [], notes: []) if problems.any?

    CheckResult.new(
      problems: [],
      variables: referenced_variables(merged.settings),
      notes: provider_key_notes(merged.settings) + channel_notes(merged.settings)
    )
  end

  # @dynamic model, reasoning, max_steps, episodes, disabled_extensions
  # @dynamic servers, channels, providers, instructions, fingerprint, env
  attr_reader(
    :model,
    :reasoning,
    :max_steps,
    :episodes,
    :disabled_extensions,
    :servers,
    :channels,
    :providers,
    :instructions,
    :fingerprint,
    :env
  )

  def initialize(
    model:,
    reasoning:,
    max_steps:,
    episodes:,
    disabled_extensions:,
    servers:,
    channels:,
    providers:,
    instructions:,
    fingerprint:,
    env:
  )
    @model = model
    @reasoning = reasoning
    @max_steps = max_steps
    @episodes = episodes
    @disabled_extensions = disabled_extensions
    @servers = servers
    @channels = channels
    @providers = providers
    @instructions = instructions
    @fingerprint = fingerprint
    @env = env
    freeze
  end

  def self.validate(profile)
    merged, problems = validate_settings(profile)
    return [merged, Lyre::Instructions::NONE, problems] if problems.any?

    instructions, instruction_problems = Lyre::Instructions.load(
      profile,
      disabled: disabled_extensions(merged.settings)
    )
    [merged, instructions, instruction_problems]
  end

  private_class_method :validate

  def self.validate_settings(profile)
    shared_label = profile.shared_settings_label
    label = profile.settings_label
    shared, shared_problems = read_settings(profile.shared_settings_path, shared_label, required: false)
    own, own_problems = read_settings(profile.settings_path, label, required: true)
    merged = Lyre::Config::Merge.call(shared: shared, shared_path: shared_label, profile: own, profile_path: label)
    file_problems = shared_problems + own_problems
    return [merged, file_problems] if file_problems.any?

    secret_problems = Lyre::Config::Secrets.check(shared, shared_label) + Lyre::Config::Secrets.check(own, label)
    [merged, secret_problems + Lyre::Config::Schema.check(merged.settings, merged.sources)]
  end

  private_class_method :validate_settings

  def self.read_settings(path, label, required:)
    text, problems = Lyre::TextFile.read(path, label, required:)
    return [{}, problems] unless text

    parsed = JSON.parse(text)
    return [{}, ["#{label}: must be a JSON object"]] unless parsed.is_a?(Hash)

    [parsed, []]
  rescue JSON::ParserError
    [{}, ["#{label}: invalid JSON"]]
  end

  private_class_method :read_settings

  def self.episodes(settings)
    episodes = settings["episodes"] || {}
    Episodes.new(
      idle_hours: episodes.fetch("idle_hours", DEFAULT_IDLE_HOURS),
      carry_messages: episodes.fetch("carry_messages", DEFAULT_CARRY_MESSAGES)
    )
  end

  private_class_method :episodes

  def self.disabled_extensions(settings) = settings.dig("extensions", "disabled") || []

  private_class_method :disabled_extensions

  def self.channels(settings)
    (settings["channels"] || {}).map do |name, channel|
      Channel.new(
        name: name,
        homeserver: channel.fetch("homeserver"),
        user: channel.fetch("user"),
        allowed: channel["allowed"] || [],
        store_key: channel.fetch("store_key")
      )
    end
  end

  private_class_method :channels

  def self.resolve_servers(settings, env)
    results = (settings.dig("mcp", "servers") || {}).map { |name, server| resolve_server(name, server, env) }
    [results.map(&:first), results.flat_map(&:last)]
  end

  private_class_method :resolve_servers

  def self.resolve_server(name, server, env)
    tools = server["tools"] || {}
    filled, problems = Lyre::Config::Secrets.fill(
      server: name,
      url: server.fetch("url"),
      headers: server["headers"] || {},
      auth: server["auth"] || {},
      env: env
    )
    resolved = Server.new(
      name: name,
      url: filled.url,
      headers: filled.headers,
      secrets: filled.secrets,
      allow: tools["allow"] || [],
      ask: tools["ask"] || [],
      timeout: server.fetch("timeout", DEFAULT_TIMEOUT),
      max_result: server.fetch("max_result", DEFAULT_MAX_RESULT)
    )
    [resolved, problems]
  end

  private_class_method :resolve_server

  def self.resolve_providers(settings, env)
    results = (settings["providers"] || {}).map do |name, provider|
      names = provider["key"]
      key, problems = Lyre::Config::Secrets.resolve_key("provider", name, names: names, env: env) if names
      resolved = Provider.new(
        name: name,
        url: provider.fetch("url"),
        key: key,
        options: provider["options"] || {}
      )
      [resolved, problems || []]
    end

    [results.map(&:first), results.flat_map(&:last)]
  end

  private_class_method :resolve_providers

  def self.referenced_variables(settings)
    servers = settings.dig("mcp", "servers") || {}
    server_variables = servers.flat_map do |_name, server|
      auth = server["auth"] || {}
      fields = Lyre::Config::Secrets.fields(url: server.fetch("url"), headers: server["headers"] || {})
      # @type var no_variables: Array[String]
      no_variables = []
      fields.flat_map { |field| auth.fetch(field, no_variables) }
    end

    (server_variables + key_variables(settings) + channels(settings).flat_map(&:store_key)).uniq
  end

  private_class_method :referenced_variables

  def self.key_variables(settings)
    (settings["providers"] || {}).values.flat_map { |provider| provider["key"] || [] }
  end

  private_class_method :key_variables

  def self.provider_key_notes(settings)
    keys = provider_keys + key_variables(settings)
    (settings.dig("mcp", "servers") || {}).flat_map do |name, server|
      ((server["auth"] || {}).values.flatten & keys).map do |key|
        "\"auth\" of server \"#{name}\" lists #{key}, so the server can get the key of a model provider"
      end
    end
  end

  private_class_method :provider_key_notes

  def self.channel_notes(settings)
    channels(settings).filter_map do |channel|
      next if channel.allowed.any?

      "\"channels.#{channel.name}.allowed\" lists nobody, so Lyre answers nobody there"
    end
  end

  private_class_method :channel_notes

  def self.provider_keys
    Riffer::Providers::Repository::REPO
      .keys
      .flat_map { |provider| Riffer::Rig::ProviderSetup.for(provider).fields.select(&:secret).flat_map(&:env) }
  end

  private_class_method :provider_keys

  def self.fingerprint_of(settings, instructions)
    contents = {"settings" => settings, "persona" => instructions.persona, "skills" => instructions.skills.texts}
    Digest::SHA256.hexdigest(JSON.generate(canonicalize(contents)))
  end

  private_class_method :fingerprint_of

  def self.canonicalize(value)
    case value
    when Hash
      value.sort.to_h { |key, child| [key, canonicalize(child)] }
    when Array
      value.map { |child| canonicalize(child) }
    else
      value
    end
  end

  private_class_method :canonicalize
end
