# frozen_string_literal: true

require "digest"
require "json"

class Lyre::Config
  Server = Data.define(:name, :url, :headers, :secrets, :oauth, :allow, :ask, :timeout, :max_result)
  OAuth = Data.define(:client_id, :client_secret, :scopes)
  Channel = Data.define(:name, :homeserver, :user, :allowed, :store_key)
  Episodes = Data.define(:idle_hours, :carry_messages, :max_tokens)
  Provider = Data.define(:name, :url, :key, :options)
  Model = Data.define(:role, :name, :reasoning)
  Speech = Data.define(:url, :key, :model, :timeout)
  Written = Data.define(:settings, :sources, :extensions, :jobs, :fingerprint)
  CheckResult = Data.define(:problems, :variables, :notes)

  # @type var no_skills: Hash[String, Array[String]]
  no_skills = {}
  WITHOUT_EXTENSIONS = {"persona" => nil, "skills" => no_skills}.freeze
  CHAT = "chat"

  DEFAULT_MAX_STEPS = 50
  DEFAULT_IDLE_HOURS = 4
  DEFAULT_CARRY_MESSAGES = 6
  DEFAULT_MAX_TOKENS = 24_000
  DEFAULT_TIMEOUT = 60
  DEFAULT_APPROVAL_SECONDS = 30 * 60
  DEFAULT_MAX_RESULT = 16_000
  DEFAULT_SPEECH_TIMEOUT = 120

  def self.load(profile, env:)
    written = read(profile)
    settings = written.settings
    env, file_problems = Lyre::Config::SecretFiles.fill(referenced_variables(settings) | provider_keys, env)
    raise Lyre::Invalid, file_problems if file_problems.any?

    servers, problems = resolve_servers(settings, env)
    providers, provider_problems = resolve_providers(settings, env)
    problems += provider_problems +
      Lyre::TimeZone.problems(
        [
          settings["timezone"],
          *written.jobs.map(&:timezone)
        ].compact.uniq
      )
    raise Lyre::Invalid, problems if problems.any?

    new(written:, servers:, providers:, env:)
  end

  def self.read(profile)
    merged, extensions, schedule, problems = validate(profile)
    raise Lyre::Invalid, problems if problems.any?

    Written.new(
      settings: merged.settings,
      sources: merged.sources.merge(schedule.jobs.to_h { |job| ["schedule.#{job.name}", profile.schedule_label] }),
      extensions: extensions,
      jobs: schedule.jobs,
      fingerprint: fingerprint_of(merged.settings, [schedule, *extensions.values])
    )
  end

  def self.check(profile)
    merged, _extensions, _schedule, problems = validate(profile)
    return CheckResult.new(problems: problems, variables: [], notes: []) if problems.any?

    CheckResult.new(
      problems: [],
      variables: referenced_variables(merged.settings),
      notes: provider_key_notes(merged.settings) + channel_notes(merged.settings)
    )
  end

  # @dynamic servers, providers, env
  attr_reader :servers, :providers, :env

  def initialize(written:, servers:, providers:, env:)
    @written = written
    @servers = servers
    @providers = providers
    @env = env
    freeze
  end

  def models = [CHAT, *Lyre::Config::Schema::ROLES].map { |role| model(role) }

  def model(role)
    settings = @written.settings
    own = settings.dig("models", role) || {}
    Model.new(
      role: role,
      name: own.fetch("model") { settings.fetch("model") },
      reasoning: own.fetch("reasoning") { settings["reasoning"] }
    )
  end

  def images? = @written.settings["images"] == true

  def speech
    own = @written.settings.dig("models", "speech")
    return unless own

    name, model = own.fetch("model").split("/", 2)
    provider = providers.to_h { |each| [each.name, each] }.fetch(name.to_s)
    Speech.new(
      url: provider.url,
      key: provider.key,
      model: model.to_s,
      timeout: own.fetch("timeout", DEFAULT_SPEECH_TIMEOUT)
    )
  end

  def sandbox
    address = @written.settings.dig("sandbox", "address")
    Lyre::Sandbox.new(address) if address && extensions.key?("ruby_eval")
  end

  def timezone = @written.settings["timezone"]

  def max_steps = @written.settings.fetch("max_steps", DEFAULT_MAX_STEPS)

  def approval_seconds = @written.settings.dig("approvals", "timeout") || DEFAULT_APPROVAL_SECONDS

  def episodes
    episodes = @written.settings["episodes"] || {}
    Episodes.new(
      idle_hours: episodes.fetch("idle_hours", DEFAULT_IDLE_HOURS),
      carry_messages: episodes.fetch("carry_messages", DEFAULT_CARRY_MESSAGES),
      max_tokens: episodes.fetch("max_tokens", DEFAULT_MAX_TOKENS)
    )
  end

  def skill_learning
    extensions.key?("learned_skills") ? @written.settings.dig("learning", "skills") || "ask" : "off"
  end

  def profile_skills = (extensions["skills"]&.contents&.fetch("skills") || WITHOUT_EXTENSIONS.fetch("skills")).keys

  def channels = Lyre::Config.channels(@written.settings)

  def extensions = @written.extensions

  def jobs = @written.jobs

  def chat_jobs? = Lyre::Config.chat_jobs?(@written.settings)

  def check_in_offers? = Lyre::Config.check_in_offers?(@written.settings)

  def fingerprint = @written.fingerprint

  def self.validate(profile)
    merged, problems = validate_settings(profile)
    return [merged, {}, Lyre::Schedule::EMPTY, problems] if problems.any?

    settings = merged.settings
    disabled = settings.dig("extensions", "disabled") || []
    extensions, extension_problems = Lyre::Extensions.load(profile, settings, disabled:)
    schedule, schedule_problems = load_schedule(profile, settings)
    [merged, extensions, schedule, extension_problems + schedule_problems]
  end

  private_class_method :validate

  def self.load_schedule(profile, settings)
    Lyre::Schedule.load(profile, channels: channels(settings).map(&:name), timezone: settings["timezone"])
  end

  private_class_method :load_schedule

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

  def self.chat_jobs?(settings)
    disabled = settings.dig("extensions", "disabled") || []
    settings.dig("schedule", "chat_jobs") != false && !disabled.include?("reminders")
  end

  def self.check_in_offers?(settings) = chat_jobs?(settings) && settings.dig("schedule", "offers") != false

  def self.backup_key(settings, env)
    names = settings.dig("backup", "key")
    raise Lyre::Invalid, ["\"backup.key\" is not set, and a backup is always encrypted"] unless names

    env, file_problems = Lyre::Config::SecretFiles.fill(names, env)
    raise Lyre::Invalid, file_problems if file_problems.any?

    key, problems = Lyre::Config::Secrets.resolve_key("setting", "backup", names:, env:)
    key || raise(Lyre::Invalid, problems)
  end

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
    oauth, oauth_problems = resolve_oauth(name, server["oauth"], env)
    client_secret = oauth&.client_secret
    resolved = Server.new(
      name: name,
      url: filled.url,
      headers: filled.headers,
      secrets: client_secret ? [*filled.secrets, client_secret] : filled.secrets,
      oauth: oauth,
      allow: tools["allow"] || [],
      ask: tools["ask"] || [],
      timeout: server.fetch("timeout", DEFAULT_TIMEOUT),
      max_result: server.fetch("max_result", DEFAULT_MAX_RESULT)
    )
    [resolved, problems + oauth_problems]
  end

  private_class_method :resolve_server

  def self.resolve_oauth(name, oauth, env)
    return [nil, []] unless oauth

    names = oauth["client_secret"]
    secret, problems = Lyre::Config::Secrets.resolve_key("server", name, names: names, env: env) if names
    resolved = OAuth.new(client_id: oauth["client_id"], client_secret: secret, scopes: oauth["scopes"] || [])
    [resolved, problems || []]
  end

  private_class_method :resolve_oauth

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
      fields.flat_map { |field| auth.fetch(field, no_variables) } +
        (server.dig("oauth", "client_secret") || no_variables)
    end

    store_keys = channels(settings).flat_map(&:store_key)
    (server_variables + key_variables(settings) + store_keys + backup_variables(settings)).uniq
  end

  private_class_method :referenced_variables

  def self.backup_variables(settings) = settings.dig("backup", "key") || []

  private_class_method :backup_variables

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

  def self.fingerprint_of(settings, files)
    contents = files.map(&:contents).reduce({"settings" => settings, **WITHOUT_EXTENSIONS}, :merge)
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
