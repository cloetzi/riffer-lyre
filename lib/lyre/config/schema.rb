# frozen_string_literal: true

require "uri"

module Lyre::Config::Schema
  extend self

  class Leaf
    # @dynamic check, required
    attr_reader :check, :required

    def initialize(check:, required: false)
      @check = check
      @required = required
      freeze
    end
  end

  class Branch
    # @dynamic children, dynamic, name_check, cross_check
    attr_reader :children, :dynamic, :name_check, :cross_check

    def initialize(children: {}, dynamic: nil, name_check: nil, cross_check: nil)
      @children = children
      @dynamic = dynamic
      @name_check = name_check
      @cross_check = cross_check
      freeze
    end
  end

  MODEL = %r{\A[^/\s]+/\S+\z}
  SERVER_NAME = /\A[A-Za-z0-9_-]+\z/
  HEADER_NAME = /\A[A-Za-z0-9!#$%&'*+.^_`|~-]+\z/
  HTTP_SCHEME = %r{\Ahttps?://}i
  PLAIN_HTTP_SCHEME = %r{\Ahttp://}i
  HOMESERVER = %r{\Ahttps?://[^/?\#@$\s]+/?\z}i
  MATRIX_USER = /\A@[^:\s]+:\S+\z/
  SCOPE = /\A[\x21\x23-\x5B\x5D-\x7E]+\z/
  LEARNING = %w[auto off].freeze
  SKILL_LEARNING = %w[ask auto off].freeze
  REASONING_LEVELS = %w[off low medium high xhigh max].freeze

  ROLES = %w[review].freeze
  SPEECH_MODEL = "models.speech.model"
  RESERVED_OPTIONS = %w[model messages tools stream stream_options].freeze

  STRING_ARRAY_CHECK = lambda do |value|
    value.is_a?(Array) && value.all?(String) ? nil : "must be an array of strings"
  end

  KEY_CHECK = lambda do |value|
    value == [] ? "must name at least one environment variable" : STRING_ARRAY_CHECK.call(value)
  end

  CLIENT_ID_CHECK = lambda do |value|
    value.is_a?(String) && !value.strip.empty? ? nil : "must be a string that is not empty"
  end

  SCOPES_CHECK = lambda do |value|
    known = value.is_a?(Array) && value.all? { |scope| scope.is_a?(String) && SCOPE.match?(scope) }
    known ? nil : "must be an array of scopes, each without spaces"
  end

  OPTIONS_CHECK = lambda do |value|
    next "must be an object" unless value.is_a?(Hash)

    reserved = value.keys & RESERVED_OPTIONS
    "may not set what Lyre sends itself: #{reserved.map(&:inspect).join(", ")}" if reserved.any?
  end

  BOOLEAN_CHECK = -> (value) { [true, false].include?(value) ? nil : "must be a boolean" }
  POSITIVE_NUMBER_CHECK = lambda do |value|
    value.is_a?(Numeric) && value.positive? && value.finite? ? nil : "must be a positive number"
  end

  POSITIVE_INTEGER_CHECK = lambda do |value|
    value.is_a?(Integer) && value.positive? ? nil : "must be a positive integer"
  end

  COUNT_CHECK = lambda do |value|
    value.is_a?(Integer) && !value.negative? ? nil : "must be a whole number, 0 or more"
  end

  LEARNING_CHECK = lambda do |value|
    LEARNING.include?(value) ? nil : "must be one of #{LEARNING.map(&:inspect).join(", ")}"
  end

  SKILL_LEARNING_CHECK = lambda do |value|
    SKILL_LEARNING.include?(value) ? nil : "must be one of #{SKILL_LEARNING.map(&:inspect).join(", ")}"
  end

  EXTENSIONS_CHECK = lambda do |value|
    problem = STRING_ARRAY_CHECK.call(value)
    next problem if problem

    unknown = Array(value) - Lyre::Extensions::ALL.keys
    "names unknown extensions: #{unknown.map(&:inspect).join(", ")}" if unknown.any?
  end

  MODEL_CHECK = lambda do |value|
    value.is_a?(String) && MODEL.match?(value) ? nil : "must be a string of the form \"provider/name\""
  end

  REASONING_CHECK = lambda do |value|
    known = value.is_a?(String) && REASONING_LEVELS.include?(value)
    known ? nil : "must be one of #{REASONING_LEVELS.map(&:inspect).join(", ")}"
  end

  TIME_ZONE_CHECK = lambda do |value|
    known = value.is_a?(String) && Lyre::TimeZone::FORM.match?(value)
    known ? nil : "must be the name of a time zone, such as \"America/New_York\""
  end

  URL_CHECK = lambda do |value|
    value.is_a?(String) && http_url?(value) ? nil : "must be an \"http://\" or \"https://\" URL"
  end

  HEADER_NAME_CHECK = lambda do |name|
    HEADER_NAME.match?(name) ? nil : "must use only the characters allowed in a header name"
  end

  HEADER_VALUE_CHECK = lambda do |value|
    next "must be a string" unless value.is_a?(String)

    value.match?(/[[:cntrl:]]/) ? "must not contain control characters" : nil
  end

  SERVER_NAME_CHECK = lambda do |name|
    SERVER_NAME.match?(name) ? nil : "must use only letters, digits, \"-\" and \"_\""
  end

  PROVIDER_NAME_CHECK = lambda do |name|
    if Riffer::Providers::Repository::REPO.key?(name.to_sym)
      next "is a provider that Lyre already knows; use another name"
    end

    SERVER_NAME_CHECK.call(name)
  end

  MODEL_PROVIDER_CHECK = lambda do |settings|
    providers = settings["providers"]
    named_models(settings).filter_map do |key, model|
      next unless model.is_a?(String) && MODEL.match?(model)

      provider = model.split("/").fetch(0)
      next if providers.is_a?(Hash) && providers.key?(provider)

      next [key, "must name a provider under \"providers\", because only those have a \"url\""] if key == SPEECH_MODEL
      next if Riffer::Providers::Repository.find(provider)

      [key, "names an unknown provider \"#{provider}\""]
    end
  end

  HOMESERVER_CHECK = lambda do |value|
    known = value.is_a?(String) && HOMESERVER.match?(value)
    known ? nil : "must be the address of a homeserver, such as \"https://matrix.example.org\""
  end

  MATRIX_USER_CHECK = lambda do |value|
    value.is_a?(String) && MATRIX_USER.match?(value) ? nil : "must be a Matrix user, such as \"@name:example.org\""
  end

  MATRIX_USERS_CHECK = lambda do |value|
    known = value.is_a?(Array) && value.none?(&MATRIX_USER_CHECK)
    known ? nil : "must be an array of Matrix users, such as \"@name:example.org\""
  end

  SANDBOX_ADDRESS_CHECK = lambda do |value|
    known = value.is_a?(String) && Lyre::Sandbox.address?(value)
    known ? nil : "must be a host and a port, such as \"sandbox:4000\""
  end

  HTTP_CHECK = -> (entry) { plain_http_problems("url", entry) }
  SERVER_CHECK = -> (entry) { plain_http_problems("url", entry) + oauth_problems(entry) }
  HOMESERVER_HTTP_CHECK = -> (entry) { plain_http_problems("homeserver", entry) }

  ROLE = Branch.new(
    children: {"model" => Leaf.new(check: MODEL_CHECK), "reasoning" => Leaf.new(check: REASONING_CHECK)}
  )

  SPEECH_ROLE = Branch.new(
    children: {
      "model" => Leaf.new(check: MODEL_CHECK, required: true),
      "timeout" => Leaf.new(check: POSITIVE_NUMBER_CHECK)
    }
  )

  SCHEMA = Branch.new(
    cross_check: MODEL_PROVIDER_CHECK,
    children: {
      "model" => Leaf.new(check: MODEL_CHECK, required: true),
      "reasoning" => Leaf.new(check: REASONING_CHECK),
      "images" => Leaf.new(check: BOOLEAN_CHECK),
      "models" => Branch.new(children: ROLES.to_h { |role| [role, ROLE] }.merge("speech" => SPEECH_ROLE)),
      "timezone" => Leaf.new(check: TIME_ZONE_CHECK),
      "max_steps" => Leaf.new(check: POSITIVE_INTEGER_CHECK),
      "episodes" => Branch.new(
        children: {
          "idle_hours" => Leaf.new(check: POSITIVE_NUMBER_CHECK),
          "carry_messages" => Leaf.new(check: COUNT_CHECK),
          "max_tokens" => Leaf.new(check: POSITIVE_INTEGER_CHECK)
        }
      ),
      "approvals" => Branch.new(children: {"timeout" => Leaf.new(check: POSITIVE_NUMBER_CHECK)}),
      "providers" => Branch.new(
        dynamic: Branch.new(
          children: {
            "url" => Leaf.new(check: URL_CHECK, required: true),
            "insecure_http" => Leaf.new(check: BOOLEAN_CHECK),
            "key" => Leaf.new(check: KEY_CHECK),
            "options" => Leaf.new(check: OPTIONS_CHECK)
          },
          cross_check: HTTP_CHECK
        ),
        name_check: PROVIDER_NAME_CHECK
      ),
      "learning" => Branch.new(
        children: {
          "memory" => Leaf.new(check: LEARNING_CHECK),
          "skills" => Leaf.new(check: SKILL_LEARNING_CHECK)
        }
      ),
      "memory" => Branch.new(children: {"max_chars" => Leaf.new(check: POSITIVE_INTEGER_CHECK)}),
      "schedule" => Branch.new(
        children: {
          "chat_jobs" => Leaf.new(check: BOOLEAN_CHECK),
          "offers" => Leaf.new(check: BOOLEAN_CHECK)
        }
      ),
      "backup" => Branch.new(children: {"key" => Leaf.new(check: KEY_CHECK, required: true)}),
      "extensions" => Branch.new(children: {"disabled" => Leaf.new(check: EXTENSIONS_CHECK)}),
      "recall" => Branch.new(children: {"max_results" => Leaf.new(check: POSITIVE_INTEGER_CHECK)}),
      "sandbox" => Branch.new(
        children: {"address" => Leaf.new(check: SANDBOX_ADDRESS_CHECK, required: true)}
      ),
      "channels" => Branch.new(
        children: {
          "matrix" => Branch.new(
            children: {
              "homeserver" => Leaf.new(check: HOMESERVER_CHECK, required: true),
              "insecure_http" => Leaf.new(check: BOOLEAN_CHECK),
              "user" => Leaf.new(check: MATRIX_USER_CHECK, required: true),
              "allowed" => Leaf.new(check: MATRIX_USERS_CHECK),
              "store_key" => Leaf.new(check: KEY_CHECK, required: true)
            },
            cross_check: HOMESERVER_HTTP_CHECK
          )
        }
      ),
      "mcp" => Branch.new(
        children: {
          "servers" => Branch.new(
            dynamic: Branch.new(
              children: {
                "url" => Leaf.new(check: URL_CHECK, required: true),
                "insecure_http" => Leaf.new(check: BOOLEAN_CHECK),
                "auth" => Branch.new(dynamic: Leaf.new(check: STRING_ARRAY_CHECK)),
                "headers" => Branch.new(
                  dynamic: Leaf.new(check: HEADER_VALUE_CHECK),
                  name_check: HEADER_NAME_CHECK
                ),
                "oauth" => Branch.new(
                  children: {
                    "client_id" => Leaf.new(check: CLIENT_ID_CHECK),
                    "client_secret" => Leaf.new(check: KEY_CHECK),
                    "scopes" => Leaf.new(check: SCOPES_CHECK)
                  }
                ),
                "tools" => Branch.new(
                  children: {
                    "allow" => Leaf.new(check: STRING_ARRAY_CHECK),
                    "ask" => Leaf.new(check: STRING_ARRAY_CHECK)
                  }
                ),
                "timeout" => Leaf.new(check: POSITIVE_NUMBER_CHECK),
                "max_result" => Leaf.new(check: POSITIVE_INTEGER_CHECK)
              },
              cross_check: SERVER_CHECK
            ),
            name_check: SERVER_NAME_CHECK
          )
        }
      )
    }
  )

  def check(settings, sources)
    check_node(SCHEMA, settings, [], sources)
  end

  private

  def named_models(settings)
    # @type var chat: [String, json]
    chat = ["model", settings["model"]]
    models = settings["models"]
    return [chat] unless models.is_a?(Hash)

    [chat, *models.filter_map { |role, own| ["models.#{role}.model", own["model"]] if own.is_a?(Hash) }]
  end

  def plain_http_problems(key, entry)
    url = entry[key]
    return [] unless url.is_a?(String) && url.match?(PLAIN_HTTP_SCHEME) && entry["insecure_http"] != true

    [[key, "must use \"https://\" or set \"insecure_http\": true"]]
  end

  def oauth_problems(entry)
    oauth = entry["oauth"]
    return [] unless oauth.is_a?(Hash)

    url = entry["url"]
    headers = entry["headers"]
    authorized = headers.is_a?(Hash) && headers.keys.any? { |name| name.casecmp?("authorization") }
    plain = url.is_a?(String) &&
      http_url?(url) &&
      !MCP::Client::OAuth::Discovery.secure_url?(without_placeholders(url))
    [
      ("can't be used together with an \"Authorization\" header" if authorized),
      ("needs an \"https://\" url, so that nobody can read the token" if plain),
      ("has a \"client_secret\" but no \"client_id\"" if oauth.key?("client_secret") && !oauth.key?("client_id"))
    ].compact.map { |problem| ["oauth", problem] }
  end

  def without_placeholders(url) = url.gsub(Lyre::Config::Secrets::PLACEHOLDER, "1")

  def http_url?(value)
    return false unless value.match?(HTTP_SCHEME)

    !URI.parse(without_placeholders(value)).host.to_s.empty?
  rescue URI::InvalidURIError
    false
  end

  def check_node(node, value, path, sources)
    return check_leaf(node, value, path, sources) if node.is_a?(Leaf)

    check_branch(node, value, path, sources)
  end

  def check_leaf(leaf, value, path, sources)
    problem = leaf.check.call(value)
    return [] unless problem

    report(path, problem, sources)
  end

  def check_branch(branch, value, path, sources)
    return report(path, "must be a hash", sources) unless value.is_a?(Hash)

    problems = value.flat_map do |key, child_value|
      child_path = path + [key]
      child = branch.children.fetch(key, nil)
      dynamic = branch.dynamic
      if child
        check_node(child, child_value, child_path, sources)
      elsif dynamic
        name_problem = branch.name_check&.call(key)
        # @type var name_problems: Array[String]
        name_problems = name_problem ? report(child_path, name_problem, sources) : []
        name_problems + check_node(dynamic, child_value, child_path, sources)
      else
        files_for(child_path, sources).map { |file| "#{file}: unknown key \"#{child_path.join(".")}\"" }
      end
    end

    problems + missing(branch, value, path) + cross_checks(branch, value, path, sources)
  end

  def missing(branch, value, path)
    branch.children.filter_map do |name, child|
      next unless child.is_a?(Leaf)
      next unless child.required && !value.key?(name)

      "missing key \"#{(path + [name]).join(".")}\""
    end
  end

  def cross_checks(branch, value, path, sources)
    cross_check = branch.cross_check
    return [] unless cross_check

    cross_check.call(value).flat_map do |key, problem|
      report(path + [key], problem, sources)
    end
  end

  def report(path, problem, sources)
    files_for(path, sources).map { |file| "#{file}: #{path.join(".").inspect} #{problem}" }
  end

  def files_for(path, sources)
    dotted = path.join(".")
    return [sources.fetch(dotted)] if sources.key?(dotted)

    sources.select { |key, _| key.start_with?("#{dotted}.") }.values.uniq
  end
end
