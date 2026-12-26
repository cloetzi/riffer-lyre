# frozen_string_literal: true

class Lyre::Agent
  def self.open(profile, env:, clock:, allow_writable: false)
    writable = Lyre::Config::ReadOnly.first_writable(profile) unless allow_writable
    raise Lyre::Invalid, [Lyre::Config::ReadOnly.problem(writable)] if writable

    config = Lyre::Config.load(profile, env:)
    servers, unreachable = Lyre::Mcp::Server.connect_all(connections(config), clock:)
    begin
      mcp, left_out = Lyre::Extensions::Mcp.call(servers, config.servers)
      persona = Lyre::Extensions::Persona.call(config.instructions.persona)
      extensions = [persona, Lyre::Extensions::Skills.call(config.instructions.skills), mcp]
      yield(new(config:, cwd: profile.path, extensions:, env:, missing: unreachable + left_out))
    ensure
      servers.each(&:close)
    end
  end

  private_class_method :new

  def self.connections(config)
    return {} if config.disabled_extensions.include?("mcp")

    config.servers.to_h do |server|
      connection = Lyre::Mcp::Connection.new(
        url: server.url,
        timeout: server.timeout,
        headers: server.headers,
        secrets: server.secrets
      )
      [server.name, connection]
    end
  end

  private_class_method :connections

  # @dynamic missing
  attr_reader :missing

  def initialize(config:, cwd:, extensions:, env:, missing:)
    @config = config
    @cwd = cwd
    @extensions = extensions
    @env = env
    @missing = missing
    freeze
  end

  def fingerprint = @config.fingerprint

  def channels = @config.channels

  def build_runtime(host:, snapshot: nil)
    Lyre::Runtime.build(@config, cwd: @cwd, extensions: @extensions, host:, env: @env, snapshot:)
  end
end
