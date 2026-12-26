# frozen_string_literal: true

module Lyre::CLI::Ask
  extend self

  CLOCK = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

  def call(profile, question, dev:, out:, err:, env:, now: Time.now)
    Lyre::Agent.open(profile, env:, clock: CLOCK, allow_writable: dev) do |agent|
      err.puts("fingerprint #{agent.fingerprint}", agent.missing)
      answer(agent, Lyre::TimeStamp.add(question, now), out, err)
    end

  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue Riffer::Error, Riffer::ArgumentError, Faraday::Error, OpenAI::Errors::Error => e
    err.puts("the model failed: #{Lyre::ModelFailure.message(e)}")
    1
  rescue Interrupt
    Lyre::CLI::Answer::INTERRUPTED
  end

  private

  def answer(agent, question, out, err)
    runtime = agent.build_runtime(host: Riffer::Rig::Hosts::Null.new)
    begin
      Lyre::CLI::Answer.call(runtime, question, out:, err:)
    ensure
      runtime.close
    end
  end
end
