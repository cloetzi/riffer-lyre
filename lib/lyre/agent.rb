# frozen_string_literal: true

class Lyre::Agent
  def self.open(profile, env:, clock:, allow_writable: false)
    writable = Lyre::Config::ReadOnly.first_writable(profile) unless allow_writable
    raise Lyre::Invalid, [Lyre::Config::ReadOnly.problem(writable)] if writable

    config = Lyre::Config.load(profile, env:)
    Lyre::TimeZone.use(config.timezone) do
      Lyre::Providers.prepare(config.providers, config.models, env: config.env)
      with_servers(config, clock) { |servers| yield(new(config:, cwd: profile.path, servers:)) }
    end
  end

  private_class_method :new

  def self.with_servers(config, clock)
    servers = Lyre::Mcp::Server.connect_all(connections(config), clock:)
    begin
      yield(servers)
    ensure
      servers.each(&:close)
    end
  end

  private_class_method :with_servers

  def self.connections(config)
    return {} unless config.extensions.key?("mcp")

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

  def model(role) = @config.model(role)

  def channels = @config.channels

  def episodes = @config.episodes

  def jobs = @config.jobs

  def env = @config.env

  def mcp = Lyre::Extensions::Mcp.call(@servers, @config.servers)

  def read_tools_again
    @servers.map { |server| Thread.new { server.read_tools_again } }.each(&:join)
    nil
  end

  def missing
    offer = mcp
    offer.down.values + offer.left_out
  end

  def build_runtime(host:, role: Lyre::Config::CHAT, mcp: self.mcp(), episode: nil, also: [], snapshot: nil)
    Lyre::Runtime.build(
      model(role),
      max_steps: @config.max_steps,
      cwd: @cwd,
      extensions: extensions(mcp, episode) + also,
      host:,
      env: @config.env,
      snapshot:
    )
  end

  def rebuild_runtime(runtime, mcp:, episode:, also: [])
    runtime.rebuild(extensions: extensions(mcp, episode) + also, settings: {})
  end

  private

  def extensions(mcp, episode)
    @config.extensions.values.filter_map { |extension| extension.build(mcp, episode) }
  end
end
