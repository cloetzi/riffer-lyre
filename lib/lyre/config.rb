# frozen_string_literal: true

require "digest"
require "json"

class Lyre::Config
  Server = Data.define(:name, :url, :headers, :secrets, :allow, :ask, :timeout, :max_result)
  Provider = Data.define(:name, :url, :key)
  Written = Data.define(:settings, :sources, :fingerprint)
  CheckResult = Data.define(:problems, :variables)

  DEFAULT_MAX_STEPS = 50
  DEFAULT_TIMEOUT = 60
  DEFAULT_MAX_RESULT = 50_000

  def self.load(profile, env:)
    written = read(profile)
    settings = written.settings
    servers, problems = resolve_servers(settings, env)
    providers, provider_problems = resolve_providers(settings, env)
    problems += provider_problems
    raise Lyre::Invalid, problems if problems.any?

    new(
      model: settings.fetch("model"),
      reasoning: settings["reasoning"],
      max_steps: settings.fetch("max_steps", DEFAULT_MAX_STEPS),
      disabled_extensions: settings.dig("extensions", "disabled") || [],
      servers: servers,
      providers: providers,
      settings: settings,
      sources: written.sources,
      fingerprint: written.fingerprint
    )
  end

  def self.read(profile)
    merged, problems = validate(profile)
    raise Lyre::Invalid, problems if problems.any?

    Written.new(settings: merged.settings, sources: merged.sources, fingerprint: fingerprint_of(merged.settings))
  end

  def self.check(profile)
    merged, problems = validate(profile)
    CheckResult.new(problems: problems, variables: problems.any? ? [] : referenced_variables(merged.settings))
  end

  # @dynamic model, reasoning, max_steps, disabled_extensions, servers, providers, settings, sources, fingerprint
  attr_reader(
    :model,
    :reasoning,
    :max_steps,
    :disabled_extensions,
    :servers,
    :providers,
    :settings,
    :sources,
    :fingerprint
  )

  def initialize(
    model:,
    reasoning:,
    max_steps:,
    disabled_extensions:,
    servers:,
    providers:,
    settings:,
    sources:,
    fingerprint:
  )
    @model = model
    @reasoning = reasoning
    @max_steps = max_steps
    @disabled_extensions = disabled_extensions
    @servers = servers
    @providers = providers
    @settings = settings
    @sources = sources
    @fingerprint = fingerprint
    freeze
  end

  def self.validate(profile)
    shared_label = profile.shared_settings_label
    label = profile.settings_label
    shared, shared_problems = read_settings(profile.shared_settings_path, shared_label, if_missing: [])
    own, own_problems = read_settings(profile.settings_path, label, if_missing: ["#{label}: file is missing"])
    merged = Lyre::Config::Merge.call(shared: shared, shared_path: shared_label, profile: own, profile_path: label)
    file_problems = shared_problems + own_problems
    return [merged, file_problems] if file_problems.any?

    secret_problems = Lyre::Config::Secrets.check(shared, shared_label) + Lyre::Config::Secrets.check(own, label)
    [merged, secret_problems + Lyre::Config::Schema.check(merged.settings, merged.sources)]
  end

  private_class_method :validate

  def self.read_settings(path, label, if_missing:)
    parsed = parse_file(path)
    return [{}, ["#{label}: must be a JSON object"]] unless parsed.is_a?(Hash)

    [parsed, []]
  rescue Errno::ENOENT
    [{}, if_missing]
  rescue SystemCallError => e
    [{}, ["#{label}: cannot be read: #{SystemCallError.new(nil, e.errno).message}"]]
  rescue JSON::ParserError
    [{}, ["#{label}: invalid JSON"]]
  end

  private_class_method :read_settings

  def self.parse_file(path)
    text = File.read(path, encoding: Encoding::UTF_8)
    raise JSON::ParserError, "not UTF-8" unless text.valid_encoding?

    JSON.parse(text)
  end

  private_class_method :parse_file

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
      key, problems = Lyre::Config::Secrets.resolve_key(provider: name, names: names, env: env) if names
      [Provider.new(name: name, url: provider.fetch("url"), key: key), problems || []]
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

    provider_variables = (settings["providers"] || {}).values.flat_map { |provider| provider["key"] || [] }
    (server_variables + provider_variables).uniq
  end

  private_class_method :referenced_variables

  def self.fingerprint_of(settings)
    Digest::SHA256.hexdigest(JSON.generate(canonicalize(settings)))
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
