# frozen_string_literal: true

class Lyre::Mcp::Authorization
  REDIRECT = "http://127.0.0.1:28467/callback"
  ABOUT_LYRE = {
    "client_name" => "Lyre",
    "redirect_uris" => [REDIRECT],
    "grant_types" => %w[authorization_code refresh_token],
    "response_types" => ["code"],
    "token_endpoint_auth_method" => "none"
  }.freeze

  def self.parameters(address)
    found = URI.decode_www_form(URI.parse(address.gsub(/\s/, "")).query.to_s).to_h
    found if found.key?("state") && (found.key?("code") || found.key?("error"))
  rescue URI::InvalidURIError, ArgumentError
    nil
  end

  def initialize(url:, client:, allowed:, request_seconds: Lyre::Mcp::SignIn::REQUEST_SECONDS)
    @url = url
    storage = MCP::Client::OAuth::InMemoryStorage.new
    storage.save_client_information(client)
    provider = MCP::Client::OAuth::Provider.new(
      client_metadata: ABOUT_LYRE,
      redirect_uri: REDIRECT,
      redirect_handler: -> (_address) { },
      storage:,
      authorization_request_validator: allowed,
      http_client_customizer: -> (http) { http.options.timeout = request_seconds }
    )
    @storage = storage
    @flow = MCP::Client::OAuth::Flow.new(provider:)
  end

  def start(challenge, scopes)
    scope = scopes.any? ? scopes.join(" ") : challenge["scope"]
    @flow.run!(server_url: @url, resource_metadata_url: challenge["resource_metadata"], scope:)
    @flow.authorization_url.to_s
  end

  def finish(parameters)
    @flow.finish!(server_url: @url, callback_params: parameters)
    [@storage.client_information, @storage.tokens]
  end
end
