# frozen_string_literal: true

require "json"
require "puma"
require "puma/server"
require "rack"

class FakeSignInServer
  Request = Data.define(:form, :authorization)

  METADATA = "/.well-known/oauth-protected-resource"

  attr_reader :access, :refresh, :renewals
  attr_writer :answer, :scope

  def initialize
    @number = 0
    @awaited = 0
    @renewals = []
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
        authorization_servers: [issuer]
      )
    end

    unless env["HTTP_AUTHORIZATION"] == "Bearer #{@valid}"
      wait_for_the_others
      return refuse(env, 401, "invalid_token")
    end

    refuse(env, 403, "insufficient_scope") if @scope && env["rack.input"].read.include?(@scope)
  end

  def call(env)
    return json(200, metadata) unless env["PATH_INFO"] == "/token"

    form = URI.decode_www_form(env["rack.input"].read).to_h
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

  def metadata
    {
      issuer:,
      authorization_endpoint: "#{issuer}/authorize",
      token_endpoint: "#{issuer}/token",
      code_challenge_methods_supported: ["S256"]
    }
  end

  def server_of(env) = "http://#{env["HTTP_HOST"]}/mcp"

  def refuse(env, status, error)
    place = "http://#{env["HTTP_HOST"]}#{METADATA}/mcp"
    [status, {"www-authenticate" => "Bearer error=\"#{error}\", resource_metadata=\"#{place}\""}, []]
  end

  def json(status, content) = [status, {"content-type" => "application/json"}, [JSON.generate(content)]]
end
