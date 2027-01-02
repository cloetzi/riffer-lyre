# frozen_string_literal: true

require "test_helper"
require "support/speech_endpoint"

describe Lyre::Hearing do
  after { @endpoint&.stop }

  def hear(answer = SpeechEndpoint.text("Hello."), media_type: "audio/ogg", stopped: -> { false })
    @endpoint = SpeechEndpoint.new(answer)
    speech = Lyre::Config::Speech.new(url: @endpoint.url, key: nil, model: "whisper", timeout: 5)
    Lyre::Hearing.call(speech, "OggS", media_type:, stopped:)
  end

  describe ".call" do
    it "ends the wait for the endpoint when it is stopped" do
      release = Queue.new
      slow = lambda do
        release.pop(timeout: 5)
        SpeechEndpoint.text("Late.")
      end

      assert_raises_with_message(Lyre::Hearing::Failed, "the wait for the text was stopped") do
        hear(slow, stopped: -> { true })
      end

    ensure
      release << true
    end

    it "keeps waiting for a slow endpoint while nothing stops it" do
      slow = lambda do
        sleep(3 * Lyre::Hearing::STOP_CHECK_SECONDS)
        SpeechEndpoint.text("Late.")
      end

      assert_equal("Late.", hear(slow))
    end

    it "says why there is no text" do
      assert_raises_with_message(
        Lyre::Hearing::Failed,
        "I couldn't turn the voice message into text: the speech endpoint refused it with status 500"
      ) { hear(SpeechEndpoint.answer(500, "")) }
    end

    it "gives the text of audio whose type has parameters" do
      assert_equal("Hello.", hear(media_type: "Audio/Ogg; codecs=opus"))
    end
  end
end
