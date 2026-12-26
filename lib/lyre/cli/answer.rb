# frozen_string_literal: true

module Lyre::CLI::Answer
  extend self

  INTERRUPTED = 130

  def call(runtime, question, out:, err:)
    stop_reason = cancel_on_interrupt(runtime) {
      Lyre::Turn.call(runtime, question, Lyre::CLI::Terminal.new(out:, err:))
    }
    case stop_reason
    when :completed
      0
    when :cancelled
      INTERRUPTED
    else
      err.puts("the answer is not complete: #{stop_reason}")
      1
    end
  end

  private

  def cancel_on_interrupt(runtime)
    previous = Signal.trap("INT") { Thread.new { runtime.cancel } }
    begin
      yield
    ensure
      Signal.trap("INT", previous)
    end
  end
end
