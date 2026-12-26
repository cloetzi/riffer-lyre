# frozen_string_literal: true

require "securerandom"

class Lyre::SideTurn
  def initialize(agent, clock:, on_turn:, &carried)
    @agent = agent
    @clock = clock
    @on_turn = on_turn
    @carried = carried
    @cancelled = false
  end

  def call(room, text)
    began = @clock.call
    # @type var messages: Array[Riffer::Messages::Base]
    messages = []
    # @type var stop_reason: Symbol?
    stop_reason = :failed
    output = LastText.new
    runtime = build_runtime(room) { |message| messages << message }
    begin
      stop_reason = Lyre::Turn.call(runtime, text, output)
    ensure
      runtime.close
      @on_turn.call(messages, stop_reason, @clock.call - began)
    end

    [stop_reason, output.answer]
  end

  def cancel
    @cancelled = true
    @runtime&.cancel
  end

  private

  def build_runtime(room)
    snapshot = Lyre::State::Transcript.snapshot(SecureRandom.uuid_v7, @carried.call(room))
    runtime = @agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, snapshot:)
    runtime.on_message do |message|
      yield(message)
      runtime.cancel if @cancelled
    end

    @runtime = runtime
  end
end
