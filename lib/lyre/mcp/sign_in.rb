# frozen_string_literal: true

class Lyre::Mcp::SignIn
  class Needed < StandardError
  end

  class NotRenewed < StandardError
  end

  REQUEST_SECONDS = 10
  REFUSED = [400, 401].freeze
  KEPT_SECRETS = 6
  NO_STATE = "which this command can't use, because it has no state folder"

  def self.of(server, oauth, saved)
    needed = "MCP server \"#{server.name}\" needs a sign-in"
    new(
      name: server.name,
      url: server.url,
      client_id: oauth.client_id,
      client_secret: oauth.client_secret,
      saved: saved || Lyre::Mcp::NoSignIns,
      problem: saved ? "#{needed}: run \"lyre mcp login #{server.name}\"" : "#{needed}, #{NO_STATE}"
    )
  end

  # @dynamic problem
  attr_reader :problem

  def initialize(name:, url:, client_id:, client_secret:, saved:, problem:, request_seconds: REQUEST_SECONDS)
    @name = name
    @url = url
    @client_id = client_id
    @client_secret = client_secret
    @saved = saved
    @problem = problem
    @request_seconds = request_seconds
    @lock = Mutex.new
    @renewing = nil
    @secrets = []
  end

  def access_token
    entry = @saved.read(@name)
    return unless ours?(entry)

    tokens = tokens_of(entry)
    token = text_at(tokens, "access_token")
    remember([token, text_at(tokens, "refresh_token"), text_at(client_of(entry), "client_secret")].compact)
    token
  end

  def signed_out? = access_token.nil?

  def secrets = @lock.synchronize { @secrets }

  def needed = Needed.new(@problem)

  def client = {"client_id" => @client_id, "client_secret" => @client_secret}.compact

  def save(client, tokens)
    kept = @client_secret ? client.except("client_secret") : client
    @saved.change(@name) { {"url" => @url, "client_id" => @client_id, "client" => kept, "tokens" => tokens} }
  end

  def forget = @saved.change(@name) { {} }

  def renew(stale, metadata_url)
    renewing = @lock.synchronize { @renewing ||= Thread.new { renew_saved(stale, metadata_url) } }
    renewing.value
    raise needed if signed_out?
  end

  def close(seconds)
    @lock.synchronize { @renewing }&.join(seconds)
    nil
  rescue NotRenewed
    nil
  end

  private

  def renew_saved(stale, metadata_url)
    Thread.current.report_on_exception = false
    @saved.change(@name) { |entry| renewed(entry, stale, metadata_url) }
  rescue SystemCallError => e
    raise NotRenewed, "its sign-in could not be saved: #{e.message}"
  ensure
    @lock.synchronize { @renewing = nil }
  end

  def renewed(entry, stale, metadata_url)
    tokens = tokens_of(entry)
    return entry unless ours?(entry) && tokens["access_token"] == stale
    return entry.except("tokens") unless text_at(tokens, "refresh_token")

    grant = Lyre::Mcp::Grant.new(tokens:, client_information: client_of(entry), seconds: @request_seconds)
    begin
      MCP::Client::OAuth::Flow.new(provider: grant).refresh!(server_url: @url, resource_metadata_url: metadata_url)
      {**entry, "tokens" => grant.tokens}
    rescue MCP::Client::OAuth::Flow::AuthorizationError => e
      raise NotRenewed, "its sign-in could not be renewed: #{e.message}" unless refused?(e)

      entry.except("tokens")
    end
  end

  def refused?(error)
    error.is_a?(MCP::Client::OAuth::Flow::InvalidGrantError) || REFUSED.include?(error.http_status)
  end

  def ours?(entry) = entry.values_at("url", "client_id") == [@url, @client_id]

  def tokens_of(entry) = hash_at(entry, "tokens")

  def client_of(entry) = hash_at(entry, "client").merge(client)

  def hash_at(entry, key)
    value = entry[key]
    value.is_a?(Hash) ? value : {}
  end

  def text_at(hash, key)
    value = hash[key]
    value if value.is_a?(String) && !value.strip.empty?
  end

  def remember(texts)
    @lock.synchronize { @secrets = (@secrets - texts + texts).last(KEPT_SECRETS) }
  end
end
