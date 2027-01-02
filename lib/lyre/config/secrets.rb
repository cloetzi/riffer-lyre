# frozen_string_literal: true

require "uri"

module Lyre::Config::Secrets
  extend self

  Filled = Data.define(:url, :headers, :secrets)

  CREDENTIAL_NAME = /
    auth(?!or)|authori[sz]|cookie|credential|key|pass|pwd|secret|session|signature|(?<![a-z])sig(?![a-z])|token
  /ix
  PLACEHOLDER = /\$\{([^}]*)\}/
  SEPARATORS = /[ :;,"]*/
  WITHOUT_LITERAL_SECRET = /
    \A(?:(?:bearer|basic|digest|token|apikey)[ ])?#{SEPARATORS}
    (?:(?:[\w.-]+="?)?#{PLACEHOLDER}#{SEPARATORS})+\z
  /ix
  URL_USER_INFO = %r{\A[^/?#]*//[^/?#]+@}
  URL_PATH_AND_QUERY = %r{\A[^/?#]*//[^/?#]*(?<path>[^?#]*)(?:\?(?<query>[^#]*))?}
  VARIABLE_NAME = /\A[A-Z][A-Z0-9_]*\z/
  UNDECLARED = "has a placeholder for which \"auth\" names no environment variable"
  MISPLACED = "may have placeholders only in its path and in the values of its parameters"
  NO_PLACEHOLDER = "may not have a placeholder; the key goes in \"key\""

  def check(settings, path)
    servers = entries(hash_at(settings, "mcp"), "servers").flat_map do |name, server|
      auth = hash_at(server, "auth")
      problems = url_problems(server["url"]) { |url| server_url_problem(url, auth) } +
        auth.flat_map { |field, names| variable_problems("auth.#{field}", names) } +
        variable_problems("oauth.client_secret", hash_at(server, "oauth")["client_secret"]) +
        header_problems(hash_at(server, "headers"), auth)
      problems.map { |key, problem| ["mcp.servers.#{name}.#{key}", problem] }
    end

    providers = entries(settings, "providers").flat_map do |name, provider|
      problems = url_problems(provider["url"]) { |url|
        provider_url_problem(url)
      } +
        variable_problems("key", provider["key"])
      problems.map { |key, problem| ["providers.#{name}.#{key}", problem] }
    end

    channels = entries(settings, "channels").flat_map do |name, channel|
      variable_problems("store_key", channel["store_key"]).map do |key, problem|
        ["channels.#{name}.#{key}", problem]
      end
    end

    backup = variable_problems("backup.key", hash_at(settings, "backup")["key"])

    (servers + providers + channels + backup).map { |key, problem| "#{path}: #{key.inspect} #{problem}" }
  end

  def fields(url:, headers:)
    [url, *headers.values].flat_map { |text| placeholders(text) }.uniq
  end

  def fill(server:, url:, headers:, auth:, env:)
    fields = fields(url:, headers:)
    secrets = fields.to_h { |field| [field, first_set(auth.fetch(field), env)] }.compact
    missing = fields - secrets.keys
    if missing.any?
      problem = missing_variables("server", server, auth.fetch_values(*missing))
      return [Filled.new(url:, headers: {}, secrets: []), [problem]]
    end

    encoded = secrets.transform_values { |secret| URI.encode_uri_component(secret) }
    filled = Filled.new(
      url: replace_placeholders(url, encoded),
      headers: headers.transform_values { |value| replace_placeholders(value, secrets) },
      secrets: secrets.values
    )
    [filled, []]
  end

  def resolve_key(kind, name, names:, env:)
    key = first_set(names, env)
    return [nil, [missing_variables(kind, name, [names])]] unless key

    [key, []]
  end

  def set?(name, env)
    !env.fetch(name, "").strip.empty?
  end

  private

  def hash_at(settings, key)
    value = settings[key]
    value.is_a?(Hash) ? value : {}
  end

  def entries(settings, key)
    hash_at(settings, key).filter_map { |name, entry| [name, entry] if entry.is_a?(Hash) }
  end

  def url_problems(url)
    return [] unless url.is_a?(String)

    problem = yield(url)
    problem ? [["url", problem]] : []
  end

  def server_url_problem(url, auth)
    path = URL_PATH_AND_QUERY.match(url).to_a[1].to_s
    parameters = parameters(url)
    fillable = [path, *parameters.map(&:last)].flat_map { |text| placeholders(text) }
    return MISPLACED if placeholders(url) != fillable
    return use_a_variable("auth") if url.match?(URL_USER_INFO) || literal_credential?(parameters)

    UNDECLARED if undeclared?(url, auth)
  end

  def provider_url_problem(url)
    return NO_PLACEHOLDER if placeholders(url).any?

    use_a_variable("key") if url.match?(URL_USER_INFO) || literal_credential?(parameters(url))
  end

  def parameters(url)
    URL_PATH_AND_QUERY.match(url).to_a[2].to_s.split("&").map { |parameter| parameter.partition("=") }
  end

  def literal_credential?(parameters)
    parameters.any? do |name, _equals, value|
      credential_parameter_name?(name) && !value.match?(WITHOUT_LITERAL_SECRET)
    end
  end

  def credential_parameter_name?(encoded)
    name = URI.decode_www_form_component(encoded)
    !name.valid_encoding? || name.match?(CREDENTIAL_NAME)
  rescue ArgumentError
    true
  end

  def variable_problems(key, names)
    return [] unless names.is_a?(Array) && names.grep(String).grep_v(VARIABLE_NAME).any?

    [[key, "must list only environment variable names, such as CALENDAR_KEY"]]
  end

  def use_a_variable(variables_key)
    "holds a secret; name an environment variable in \"#{variables_key}\" instead"
  end

  def header_problems(headers, auth)
    headers.filter_map do |name, value|
      next unless value.is_a?(String)

      problem = header_problem(name, value, auth)
      ["headers.#{name}", problem] if problem
    end
  end

  def header_problem(name, value, auth)
    return use_a_variable("auth") if name.match?(CREDENTIAL_NAME) && !value.match?(WITHOUT_LITERAL_SECRET)

    UNDECLARED if undeclared?(value, auth)
  end

  def undeclared?(text, auth)
    placeholders(text).any? { |field| Array(auth[field]).empty? }
  end

  def placeholders(value)
    value.scan(PLACEHOLDER).flatten
  end

  def replace_placeholders(text, values)
    text.gsub(PLACEHOLDER) { |placeholder| values.fetch(placeholder[2..-2]) }
  end

  def first_set(names, env)
    name = names.find { |candidate| set?(candidate, env) }
    env.fetch(name) if name
  end

  def missing_variables(kind, name, alternatives)
    variables = alternatives.map { |names| names.map { |variable| printable(variable) }.join(" or ") }
    "#{kind} \"#{name}\" is missing environment variables: #{variables.join(", ")}"
  end

  def printable(name)
    name.match?(VARIABLE_NAME) ? name : "(not a variable name)"
  end
end
