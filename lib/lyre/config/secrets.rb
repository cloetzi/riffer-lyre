# frozen_string_literal: true

require "uri"

module Lyre::Config::Secrets
  extend self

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
  VARIABLE_NAME = /\A[A-Z][A-Z0-9_]*\z/
  USE_A_VARIABLE = "holds a secret; name an environment variable in \"auth\" instead"

  def check(settings, path)
    hash_at(hash_at(settings, "mcp"), "servers").flat_map do |name, server|
      next [] unless server.is_a?(Hash)

      auth = hash_at(server, "auth")
      problems = url_problems(server["url"]) + auth_problems(auth) + header_problems(hash_at(server, "headers"), auth)
      problems.map { |key, problem| "#{path}: #{"mcp.servers.#{name}.#{key}".inspect} #{problem}" }
    end
  end

  def resolve_headers(server:, headers:, auth:, env:)
    fields = headers.values.flat_map { |value| placeholders(value) }.uniq
    secrets = fields.to_h { |field| [field, first_set(auth.fetch(field), env)] }.compact
    missing = fields - secrets.keys
    return [{}, [missing_variables(server, auth.fetch_values(*missing))]] if missing.any?

    filled_in = headers.transform_values do |value|
      value.gsub(PLACEHOLDER) { |placeholder| secrets.fetch(placeholder[2..-2]) }
    end

    [filled_in, []]
  end

  def set?(name, env)
    !env.fetch(name, "").strip.empty?
  end

  private

  def hash_at(settings, key)
    value = settings[key]
    value.is_a?(Hash) ? value : {}
  end

  def url_problems(url)
    return [] unless url.is_a?(String) && (url.match?(URL_USER_INFO) || credential_parameter?(url))

    [["url", USE_A_VARIABLE]]
  end

  def credential_parameter?(url)
    query = url[/\?([^#]*)/, 1].to_s
    query.split("&").any? { |parameter| credential_parameter_name?(parameter[/\A[^=]*/].to_s) }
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
    return unless placeholders(value).any? { |field| Array(auth[field]).empty? }

    "has a placeholder for which \"auth\" names no environment variable"
  end

  def placeholders(value)
    value.scan(PLACEHOLDER).flatten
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
