# frozen_string_literal: true

module Lyre::CLI::Ask
  extend self

  CLOCK = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

  def call(profile, question, out:, err:, env:)
    config = Lyre::Config.load(profile, env:)
    err.puts("fingerprint #{config.fingerprint}")
    with_servers(config, err) do |servers|
      with_runtime(config, servers, profile, err, env) { |runtime|
        Lyre::CLI::Answer.call(runtime, question, out:, err:)
      }
    end

  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue Riffer::Error, Riffer::ArgumentError, Faraday::Error, OpenAI::Errors::Error => e
    err.puts("the model failed: #{failure(e).split.join(" ")}")
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  private

  def failure(error)
    return "#{error.message} url=#{error.url}" if error.is_a?(OpenAI::Errors::APIConnectionError)

    Riffer::Rig::Runtime::ErrorMessage.of(error)
  end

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

  def with_runtime(config, servers, profile, err, env)
    mcp, notices = Lyre::Extensions::Mcp.call(servers, config.servers)
    err.puts(notices)
    persona = Lyre::Extensions::Persona.call(profile.persona_path)
    extensions = [persona, Lyre::Extensions::Skills.call(profile.skills_dir), mcp]
    runtime = Lyre::Runtime.build(config, cwd: profile.path, extensions:, host: Riffer::Rig::Hosts::Null.new, env:)
    begin
      yield(runtime)
    ensure
      runtime.close
    end
  end
end
