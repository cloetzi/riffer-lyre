# frozen_string_literal: true

module Lyre::CLI::Mcp
  extend self

  def list(profile, state_dir, out:, err:, env:)
    with_servers(profile, state_dir, err, env) do |servers|
      out.puts("No MCP server in the settings has \"oauth\", so none needs a sign-in.") if servers.empty?
      servers.each do |server, _scopes, sign_in|
        out.puts("#{server.name}: #{sign_in.signed_out? ? "not signed in" : "signed in"}")
      end
    end
  end

  def login(profile, state_dir, name, input:, out:, err:, env:)
    with_servers(profile, state_dir, err, env) do |servers|
      server, scopes, sign_in = find(servers, name)
      Lyre::CLI::McpLogin.new(server, scopes, sign_in, input:, out:).run
    end
  end

  def logout(profile, state_dir, name, out:, err:, env:)
    with_servers(profile, state_dir, err, env) do |servers|
      _server, _scopes, sign_in = find(servers, name)
      sign_in.forget
      out.puts("Lyre has no sign-in to #{name} any more.")
    end
  end

  private

  def with_servers(profile, state_dir, err, env)
    config = Lyre::Config.load(profile, env:)
    Lyre::State.open_beside(state_dir, profile:) do |beside|
      yield(servers_with_sign_in(config, beside.sign_ins))
    end

    0
  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue SystemCallError => e
    err.puts("the sign-ins cannot be read or changed: #{e.message}")
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  def servers_with_sign_in(config, sign_ins)
    config.servers.filter_map do |server|
      oauth = server.oauth
      [server, oauth.scopes, Lyre::Mcp::SignIn.of(server, oauth, sign_ins)] if oauth
    end
  end

  def find(servers, name)
    servers.find { |server, _scopes, _sign_in| server.name == name } ||
      raise(Lyre::Invalid, ["no MCP server #{name.inspect} with \"oauth\" is in the settings"])
  end
end
