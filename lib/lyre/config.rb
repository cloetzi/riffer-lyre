# frozen_string_literal: true

require "digest"
require "json"

class Lyre::Config
  class Invalid < StandardError
  end

  Server = Data.define(:name, :url, :headers, :allow, :ask, :timeout, :max_result)
  Written = Data.define(:settings, :sources, :fingerprint)
  CheckResult = Data.define(:problems, :variables)

  DEFAULT_MAX_STEPS = 50
  DEFAULT_TIMEOUT = 60
  DEFAULT_MAX_RESULT = 50_000

  def self.load(profile_dir, env:)
    written = read(profile_dir)
    settings = written.settings
    servers, server_problems = resolve_servers(settings, env)
    raise Invalid, server_problems.join("\n") if server_problems.any?

    new(
      model: settings.fetch("model"),
      reasoning: settings["reasoning"],
      max_steps: settings.fetch("max_steps", DEFAULT_MAX_STEPS),
      disabled_extensions: settings.dig("extensions", "disabled") || [],
      servers: servers,
      settings: settings,
      sources: written.sources,
      fingerprint: written.fingerprint
    )
  end

  def self.read(profile_dir)
    settings, sources = validate(profile_dir)
    Written.new(settings: settings, sources: sources, fingerprint: fingerprint_of(settings))
  end

  def self.check(profile_dir)
    settings, = validate(profile_dir)
    CheckResult.new(problems: [], variables: referenced_variables(settings))
  rescue Invalid => e
    CheckResult.new(problems: e.message.split("\n"), variables: [])
  end

  # @dynamic model, reasoning, max_steps, disabled_extensions, servers, settings, sources, fingerprint
  attr_reader :model, :reasoning, :max_steps, :disabled_extensions, :servers, :settings, :sources, :fingerprint

  def initialize(model:, reasoning:, max_steps:, disabled_extensions:, servers:, settings:, sources:, fingerprint:)
    @model = model
    @reasoning = reasoning
    @max_steps = max_steps
    @disabled_extensions = disabled_extensions
    @servers = servers
    @settings = settings
    @sources = sources
    @fingerprint = fingerprint
    freeze
  end

  def self.validate(profile_dir)
    profiles_dir, profile_name = File.split(File.absolute_path(profile_dir))
    shared_path = File.join(profiles_dir, "_shared", "settings.json")
    profile_path = File.join(profile_dir, ".riffer", "settings.json")
    shared_display = "_shared/settings.json"
    profile_display = "#{profile_name}/.riffer/settings.json".force_encoding(Encoding::UTF_8)

    shared, shared_problems = read_optional_settings(shared_path, shared_display)
    profile = begin
      read_required_settings(profile_path, profile_display)
    rescue Invalid => e
      raise Invalid, (shared_problems + [e.message]).join("\n")
    end

    raise Invalid, shared_problems.join("\n") if shared_problems.any?

    validate_settings(shared, profile, shared_display, profile_display)
  end

  private_class_method :validate

  def self.validate_settings(shared, profile, shared_display, profile_display)
    # @type var no_shared_problems: Array[String]
    no_shared_problems = []
    secret_problems = (shared ? Lyre::Config::Secrets.check(shared, shared_display) : no_shared_problems) +
      Lyre::Config::Secrets.check(profile, profile_display)

    merged = Lyre::Config::Merge.call(
      shared: shared,
      shared_path: shared_display,
      profile: profile,
      profile_path: profile_display
    )
    schema_problems = Lyre::Config::Schema.check(merged.settings, merged.sources)

    problems = secret_problems + schema_problems
    raise Invalid, problems.join("\n") if problems.any?

    [merged.settings, merged.sources]
  end

  private_class_method :validate_settings

  def self.read_required_settings(path, display)
    parsed = parse_file(path)
    raise Invalid, "#{display}: must be a JSON object" unless parsed.is_a?(Hash)

    parsed
  rescue Errno::ENOENT
    raise Invalid, "#{display}: file is missing"
  rescue JSON::ParserError
    raise Invalid, "#{display}: invalid JSON"
  end

  private_class_method :read_required_settings

  def self.read_optional_settings(path, display)
    parsed = parse_file(path)
    return [nil, ["#{display}: must be a JSON object"]] unless parsed.is_a?(Hash)

    [parsed, []]
  rescue Errno::ENOENT
    [nil, []]
  rescue JSON::ParserError
    [nil, ["#{display}: invalid JSON"]]
  end

  private_class_method :read_optional_settings

  def self.parse_file(path)
    text = File.read(path, encoding: Encoding::UTF_8)
    raise JSON::ParserError, "not UTF-8" unless text.valid_encoding?

    JSON.parse(text)
  end

  private_class_method :parse_file

  def self.resolve_servers(settings, env)
    servers = settings.dig("mcp", "servers") || {}
    # @type var problems: Array[String]
    problems = []
    resolved = servers.map do |name, server|
      result = Lyre::Config::Secrets.resolve_headers(
        server: name,
        headers: server["headers"] || {},
        auth: server["auth"] || {},
        env: env
      )
      if result.is_a?(String)
        problems << result
        nil
      else
        tools = server["tools"] || {}
        Server.new(
          name: name,
          url: server.fetch("url"),
          headers: result,
          allow: tools["allow"] || [],
          ask: tools["ask"] || [],
          timeout: server.fetch("timeout", DEFAULT_TIMEOUT),
          max_result: server.fetch("max_result", DEFAULT_MAX_RESULT)
        )
      end
    end

    [resolved.compact, problems]
  end

  private_class_method :resolve_servers

  def self.referenced_variables(settings)
    servers = settings.dig("mcp", "servers") || {}
    servers
      .flat_map do |_name, server|
        headers = server["headers"] || {}
        auth = server["auth"] || {}
        fields = headers.values.flat_map { |value| value.scan(Lyre::Config::Secrets::PLACEHOLDER).flatten }.uniq
        # @type var no_variables: Array[String]
        no_variables = []
        fields.flat_map { |field| auth.fetch(field, no_variables) }
      end
      .uniq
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
