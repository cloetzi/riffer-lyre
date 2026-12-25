# frozen_string_literal: true

module Lyre::CLI::Answer
  extend self

  INTERRUPTED = 130

  def call(runtime, question, out:, err:)
    stop_reason = cancel_on_interrupt(runtime) { print_turn(runtime, question, out, err) }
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

  def print_turn(runtime, question, out, err)
    # @type var stop_reason: Symbol?
    stop_reason = nil
    text = +""
    begin
      runtime.prompt(question) do |event|
        case event
        when Riffer::StreamEvents::TextDelta
          text << event.content
          out.write(event.content)
          out.flush
        when Riffer::StreamEvents::TextDone
          end_line(text, out)
          text = +""
        when Riffer::Rig::Events::Notify
          err.puts(event.message)
        when Riffer::Rig::Events::TurnEnd
          stop_reason = event.stop_reason
        end
      end

    ensure
      end_line(text, out)
    end

    stop_reason
  end

  def end_line(text, out)
    out.puts unless text.empty? || text.end_with?("\n")
  end
end
