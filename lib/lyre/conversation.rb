# frozen_string_literal: true

class Lyre::Conversation
  # @dynamic id
  attr_reader :id

  def initialize(id:, agent:, sessions:, clock:)
    @id = id
    @agent = agent
    @sessions = sessions
    @clock = clock
  end

  def turn(text, output, stopped:)
    @stopped = stopped
    Lyre::Turn.call(@runtime ||= build_runtime, text, output)
  end

  def cancel
    @runtime&.cancel
  end

  def open? = !@runtime.nil?

  def close
    @runtime&.close
    @runtime = nil
  end

  private

  def build_runtime
    snapshot = Lyre::State::Transcript.snapshot(@sessions, @id)
    runtime = @agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, snapshot:)
    Lyre::State::Transcript.record(runtime, @sessions, clock: @clock)
    runtime.on_message { runtime.cancel if @stopped.call }
    runtime
  end
end
