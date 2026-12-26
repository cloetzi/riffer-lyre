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
  USE_A_VARIABLE = "holds a secret; name an environment variable in \"auth\" instead"
  UNDECLARED = "has a placeholder for which \"auth\" names no environment variable"
  MISPLACED = "may have placeholders only in its path and in the values of its parameters"

  def check(settings, path)
    hash_at(hash_at(settings, "mcp"), "servers").flat_map do |name, server|
      next [] unless server.is_a?(Hash)

      auth = hash_at(server, "auth")
      problems = url_problems(server["url"], auth) +
        auth_problems(auth) +
        header_problems(hash_at(server, "headers"), auth)
      problems.map { |key, problem| "#{path}: #{"mcp.servers.#{name}.#{key}".inspect} #{problem}" }
    end
  end

  def fields(url:, headers:)
    [url, *headers.values].flat_map { |text| placeholders(text) }.uniq
  end

  def fill(server:, url:, headers:, auth:, env:)
    fields = fields(url:, headers:)
    secrets = fields.to_h { |field| [field, first_set(auth.fetch(field), env)] }.compact
    missing = fields - secrets.keys
    if missing.any?
      return [Filled.new(url:, headers: {}, secrets: []), [missing_variables(server, auth.fetch_values(*missing))]]
    end

    encoded = secrets.transform_values { |secret| URI.encode_uri_component(secret) }
    filled = Filled.new(
      url: replace_placeholders(url, encoded),
      headers: headers.transform_values { |value| replace_placeholders(value, secrets) },
      secrets: secrets.values
    )
    [filled, []]
  end

  def set?(name, env)
    !env.fetch(name, "").strip.empty?
  end

  private

  def hash_at(settings, key)
    value = settings[key]
    value.is_a?(Hash) ? value : {}
  end

  def url_problems(url, auth)
    return [] unless url.is_a?(String)

    problem = url_problem(url, auth)
    problem ? [["url", problem]] : []
  end

  def url_problem(url, auth)
    _url, path, query = URL_PATH_AND_QUERY.match(url).to_a
    parameters = query.to_s.split("&").map { |parameter| parameter.partition("=") }
    fillable = [path.to_s, *parameters.map(&:last)].flat_map { |text| placeholders(text) }
    return MISPLACED if placeholders(url) != fillable
    return USE_A_VARIABLE if url.match?(URL_USER_INFO) || literal_credential?(parameters)

    UNDECLARED if undeclared?(url, auth)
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

  def auth_problems(auth)
    auth.filter_map do |field, names|
      next unless names.is_a?(Array) && names.grep(String).grep_v(VARIABLE_NAME).any?

      ["auth.#{field}", "must list only environment variable names, such as CALENDAR_KEY"]
    end
  end

  def header_problems(headers, auth)
    headers.filter_map do |name, value|
      next unless value.is_a?(String)

      problem = header_problem(name, value, auth)
      ["headers.#{name}", problem] if problem
    end
  end

  def header_problem(name, value, auth)
    return USE_A_VARIABLE if name.match?(CREDENTIAL_NAME) && !value.match?(WITHOUT_LITERAL_SECRET)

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

  def missing_variables(server, alternatives)
    variables = alternatives.map { |names| names.map { |name| printable(name) }.join(" or ") }
    "server \"#{server}\" is missing environment variables: #{variables.join(", ")}"
  end

  def printable(name)
    name.match?(VARIABLE_NAME) ? name : "(not a variable name)"
  end
end
