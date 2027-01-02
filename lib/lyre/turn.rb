# frozen_string_literal: true

module Lyre::Turn
  def self.call(runtime, text, output)
    # @type var stop_reason: Symbol?
    stop_reason = nil
    writing = false
    ended = false
    end_text = lambda do
      output.end_text if writing
      writing = ended = false
    end

    begin
      runtime.prompt(text) do |event|
        case event
        when Riffer::StreamEvents::TextDelta
          end_text.call if ended
          writing = true
          output.text(event.content)
        when Riffer::StreamEvents::TextDone
          ended = writing
        when Riffer::StreamEvents::ToolCallDelta, Riffer::StreamEvents::ToolCallDone
          end_text.call
        when Riffer::Rig::Events::Notify
          end_text.call
          output.notice(event.message.to_s) unless event.message == Lyre::Joining::STOPPED
        when Riffer::Rig::Events::TurnEnd
          stop_reason = event.stop_reason
        end
      end

    ensure
      stop_reason == :completed && writing ? output.end_answer : end_text.call
    end

    stop_reason
  end
end
