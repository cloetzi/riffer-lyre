# frozen_string_literal: true

class Lyre::Conversation
  # @dynamic id
  attr_reader :id

  def initialize(id:, agent:, sessions:, clock:, on_turn: -> (_messages, _stop_reason, _seconds) { })
    @id = id
    @agent = agent
    @sessions = sessions
    @clock = clock
    @on_turn = on_turn
    @messages = []
  end

  def turn(text, output, stopped:)
    @stopped = stopped
    @messages = []
    began = @clock.call
    # @type var stop_reason: Symbol?
    stop_reason = :failed
    begin
      stop_reason = Lyre::Turn.call(@runtime ||= build_runtime, text, output)
    ensure
      @on_turn.call(@messages, stop_reason, @clock.call - began)
    end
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
    runtime.on_message do |message|
      @messages << message
      runtime.cancel if @stopped.call
    end

    runtime
  end
end
