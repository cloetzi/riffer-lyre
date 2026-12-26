# frozen_string_literal: true

class Lyre::Agent
  def self.open(profile, env:, clock:, allow_writable: false)
    writable = Lyre::Config::ReadOnly.first_writable(profile) unless allow_writable
    raise Lyre::Invalid, [Lyre::Config::ReadOnly.problem(writable)] if writable

    config = Lyre::Config.load(profile, env:)
    servers = Lyre::Mcp::Server.connect_all(connections(config), clock:)
    begin
      yield(new(config:, cwd: profile.path, servers:))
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

  def initialize(config:, cwd:, servers:)
    @config = config
    @cwd = cwd
    @servers = servers
    freeze
  end

  def fingerprint = @config.fingerprint

  def channels = @config.channels

  def episodes = @config.episodes

  def env = @config.env

  def mcp = Lyre::Extensions::Mcp.call(@servers, @config.servers)

  def missing
    offer = mcp
    offer.down.values + offer.left_out
  end

  def build_runtime(host:, mcp: self.mcp(), snapshot: nil)
    Lyre::Runtime.build(@config, cwd: @cwd, extensions: extensions(mcp), host:, env: @config.env, snapshot:)
  end

  def rebuild_runtime(runtime, mcp:)
    Lyre::Runtime.rebuild(runtime, @config, extensions: extensions(mcp))
  end

  private

  def extensions(mcp)
    instructions = @config.instructions
    [
      Lyre::Extensions::Persona.call(instructions.persona),
      Lyre::Extensions::Skills.call(instructions.skills),
      mcp.extension
    ]
  end
end
