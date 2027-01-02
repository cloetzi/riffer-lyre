# frozen_string_literal: true

class Lyre::Agent
  REVIEW = "review"
  NO_STATE = "which this command can't use, because it has no state folder"

  def self.open(profile, env:, clock:, allow_writable: false, sign_ins: nil)
    writable = Lyre::Config::ReadOnly.first_writable(profile) unless allow_writable
    raise Lyre::Invalid, [Lyre::Config::ReadOnly.problem(writable)] if writable

    config = Lyre::Config.load(profile, env:)
    Lyre::TimeZone.use(config.timezone) do
      Lyre::Providers.prepare(config.providers, config.models, env: config.env)
      with_servers(config, clock, sign_ins) { |servers| yield(new(config:, cwd: profile.path, servers:)) }
    end
  end

  private_class_method :new

  def self.with_servers(config, clock, sign_ins)
    servers = Lyre::Mcp::Server.connect_all(connections(config, sign_ins), clock:)
    begin
      yield(servers)
    ensure
      servers.each(&:close)
    end
  end

  private_class_method :with_servers

  def self.connections(config, sign_ins)
    return {} unless config.extensions.key?("mcp")

    config.servers.to_h do |server|
      connection = Lyre::Mcp::Connection.new(
        url: server.url,
        timeout: server.timeout,
        headers: server.headers,
        secrets: server.secrets,
        sign_in: sign_in(server, sign_ins)
      )
      [server.name, connection]
    end
  end

  private_class_method :connections

  def self.sign_in(server, sign_ins)
    oauth = server.oauth
    return unless oauth

    needed = "MCP server \"#{server.name}\" needs a sign-in"
    Lyre::Mcp::SignIn.new(
      name: server.name,
      url: server.url,
      client_id: oauth.client_id,
      client_secret: oauth.client_secret,
      saved: sign_ins || Lyre::Mcp::NoSignIns,
      problem: sign_ins ? "#{needed}: run \"lyre mcp login #{server.name}\"" : "#{needed}, #{NO_STATE}"
    )
  end

  private_class_method :sign_in

  def initialize(config:, cwd:, servers:)
    @config = config
    @cwd = cwd
    @servers = servers
    freeze
  end

  def fingerprint = @config.fingerprint

  def model(role) = @config.model(role)

  def images? = @config.images?

  def speech = @config.speech

  def channels = @config.channels

  def episodes = @config.episodes

  def jobs = @config.jobs

  def chat_jobs? = @config.chat_jobs?

  def check_in_offers? = @config.check_in_offers?

  def skill_learning = @config.skill_learning

  def profile_skills = @config.profile_skills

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

  def build_runtime(host:, mcp: self.mcp(), episode: nil, also: [], snapshot: nil)
    build(Lyre::Config::CHAT, extensions(mcp, episode) + also, host:, snapshot:)
  end

  def build_review(episode, extensions)
    memory = @config.extensions["memory"]&.build(mcp, episode)
    build(REVIEW, [memory, *extensions].compact, host: Riffer::Rig::Hosts::Null.new, snapshot: nil)
  end

  def rebuild_runtime(runtime, mcp:, episode:, also: [])
    runtime.rebuild(extensions: extensions(mcp, episode) + also, settings: {})
  end

  private

  def build(role, extensions, host:, snapshot:)
    Lyre::Runtime.build(
      model(role),
      max_steps: @config.max_steps,
      cwd: @cwd,
      extensions:,
      host:,
      env: @config.env,
      snapshot:
    )
  end

  def extensions(mcp, episode)
    @config.extensions.values.filter_map { |extension| extension.build(mcp, episode) }
  end
end
