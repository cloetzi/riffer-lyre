# frozen_string_literal: true

module Lyre::CLI::Ask
  extend self

  CLOCK = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

  def call(profile_dir, question, out:, err:, env:)
    config = Lyre::Config.load(profile_dir, env:)
    err.puts("fingerprint #{config.fingerprint}")
    with_servers(config, err) do |servers|
      with_runtime(config, servers, profile_dir, env) { |runtime|
        Lyre::CLI::Answer.call(runtime, question, out:, err:)
      }
    end

  rescue Lyre::Config::Invalid, Lyre::Runtime::Invalid => e
    err.puts(e.message)
    1
  rescue Riffer::Error, Riffer::ArgumentError, Faraday::Error => e
    err.puts("the model failed: #{e.message.split.join(" ")}")
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  private

  def with_servers(config, err)
    servers, problems = Lyre::Mcp::Server.connect_all(connections(config), clock: CLOCK)
    begin
      err.puts(problems)
      yield(servers)
    ensure
      servers.each(&:close)
    end
  end

  def connections(config)
    return {} if config.disabled_extensions.include?("mcp")

    config.servers.to_h do |server|
      [server.name, Lyre::Mcp::Connection.new(url: server.url, timeout: server.timeout, headers: server.headers)]
    end
  end

  def with_runtime(config, servers, profile_dir, env)
    mcp = Lyre::Extensions::Mcp.call(servers, config.servers)
    raise Lyre::Runtime::Invalid, mcp if mcp.is_a?(String)

    extensions = [Lyre::Extensions::Persona.call(profile_dir), Lyre::Extensions::Skills.call(profile_dir), mcp]
    runtime = Lyre::Runtime.build(config, profile_dir:, extensions:, host: Riffer::Rig::Hosts::Null.new, env:)
    begin
      yield(runtime)
    ensure
      runtime.close
    end
  end
end
