# frozen_string_literal: true

require "digest"
require "json"
require "puma"
require "puma/server"
require "rack"

class FakeSignInServer
  Request = Data.define(:form, :authorization)

  METADATA = "/.well-known/oauth-protected-resource"

  attr_reader :access, :refresh, :renewals, :registrations, :exchanges
  attr_writer :answer, :scope, :offered_scopes, :challenged_scope, :registers, :pause

  def initialize
    @number = 0
    @awaited = 0
    @renewals = []
    @registrations = []
    @exchanges = []
    @codes = {}
    @registers = true
    @pause = 0
    @mutex = Mutex.new
    issue
    @puma = Puma::Server.new(self, nil, log_writer: Puma::LogWriter.null)
    @port = @puma.add_tcp_listener("127.0.0.1", 0).addr[1]
    @puma.run
  end

  def issuer = "http://127.0.0.1:#{@port}"

  def tokens = {"access_token" => access, "refresh_token" => refresh, "token_type" => "Bearer"}

  def expire = @mutex.synchronize { @valid = nil }

  def accept_again = @mutex.synchronize { @valid = @access }

  def refuse_together(count) = @mutex.synchronize { @awaited = count }

  def guard(env)
    if env["PATH_INFO"].start_with?(METADATA)
      return json(
        200,
        resource: server_of(env),
        authorization_servers: [issuer],
        scopes_supported: @offered_scopes
      )
    end

    unless env["HTTP_AUTHORIZATION"] == "Bearer #{@valid}"
      wait_for_the_others
      return refuse(env, 401, "invalid_token")
    end

    refuse(env, 403, "insufficient_scope") if @scope && env["rack.input"].read.include?(@scope)
  end

  def approve(address)
    asked = URI.decode_www_form(URI(address).query).to_h
    code = "code-hunter#{@codes.size + 1}"
    @codes[code] = asked
    "#{asked.fetch("redirect_uri")}?#{URI.encode_www_form(code:, state: asked.fetch("state"), iss: issuer)}"
  end

  def call(env)
    return register(JSON.parse(env["rack.input"].read)) if env["PATH_INFO"] == "/register"
    unless env["PATH_INFO"] == "/token"
      sleep(@pause)
      return json(200, metadata)
    end

    form = URI.decode_www_form(env["rack.input"].read).to_h
    return exchange(form, env["HTTP_AUTHORIZATION"]) if form["grant_type"] == "authorization_code"

    @mutex.synchronize { @renewals << Request.new(form:, authorization: env["HTTP_AUTHORIZATION"]) }
    @answer&.call || renew(form)
  end

  def stop = @puma.stop(true)

  private

  def wait_for_the_others
    @mutex.synchronize { @awaited -= 1 }
    sleep(0.01) while @awaited.positive?
  end

  def issue
    @number += 1
    @valid = @access = "access-hunter#{@number}"
    @refresh = "refresh-hunter#{@number}"
  end

  def renew(form)
    @mutex.synchronize do
      return json(400, error: "invalid_grant") unless form["refresh_token"] == @refresh

      issue
      json(200, tokens)
    end
  end

  def register(client)
    @registrations << client
    json(
      201,
      client_id: "registered",
      client_secret: "client-hunter2",
      token_endpoint_auth_method: "client_secret_post"
    )
  end

  def exchange(form, authorization)
    @exchanges << Request.new(form:, authorization:)
    asked = @codes.delete(form["code"])
    proof = [Digest::SHA256.digest(form.fetch("code_verifier"))].pack("m0").tr("+/", "-_").delete("=")
    same = asked &&
      asked.values_at("code_challenge", "redirect_uri", "resource") == [
        proof,
        *form.values_at("redirect_uri", "resource")
      ]
    return json(400, error: "invalid_grant", error_description: "unknown code") unless same

    issue
    json(200, tokens)
  end

  def metadata
    {
      registration_endpoint: ("#{issuer}/register" if @registers),
      issuer:,
      authorization_endpoint: "#{issuer}/authorize",
      token_endpoint: "#{issuer}/token",
      code_challenge_methods_supported: ["S256"]
    }.compact
  end

  def server_of(env) = "http://#{env["HTTP_HOST"]}/mcp"

  def refuse(env, status, error)
    scope = ", scope=\"#{@challenged_scope}\"" if @challenged_scope
    place = "http://#{env["HTTP_HOST"]}#{METADATA}/mcp"
    [status, {"www-authenticate" => "Bearer error=\"#{error}\", resource_metadata=\"#{place}\"#{scope}"}, []]
  end

  def json(status, content) = [status, {"content-type" => "application/json"}, [JSON.generate(content)]]
end
