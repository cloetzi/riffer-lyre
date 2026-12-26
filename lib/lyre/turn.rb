# frozen_string_literal: true

module Lyre::Turn
  def self.call(runtime, text, output)
    # @type var stop_reason: Symbol?
    stop_reason = nil
    writing = false
    begin
      runtime.prompt(text) do |event|
        case event
        when Riffer::StreamEvents::TextDelta
          writing = true
          output.text(event.content)
        when Riffer::StreamEvents::TextDone
          output.end_text if writing
          writing = false
        when Riffer::Rig::Events::Notify
          output.notice(event.message.to_s)
        when Riffer::Rig::Events::TurnEnd
          stop_reason = event.stop_reason
        end
      end

    ensure
      output.end_text if writing
    end

    stop_reason
  end
end
