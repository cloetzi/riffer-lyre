# frozen_string_literal: true

module Lyre::Hearing
  class Failed < StandardError
  end

  STOP_CHECK_SECONDS = 0.1

  def self.call(speech, audio, media_type:, stopped:)
    content_type = media_type.split(";").fetch(0, "").strip.downcase
    worker = Thread.new { Lyre::Transcription.call(speech, audio, content_type:) }
    worker.report_on_exception = false
    begin
      until worker.join(STOP_CHECK_SECONDS)
        raise Failed, "the wait for the text was stopped" if stopped.call
      end

      text_of(worker.value)
    ensure
      worker.kill
    end
  end

  def self.text_of(result)
    return result.text if result.is_a?(Lyre::Transcription::Heard)

    raise Failed, "I couldn't turn the voice message into text: #{result.reason}"
  end

  private_class_method :text_of
end
