# frozen_string_literal: true

require "test_helper"
require "support/environment"
require "support/speech_endpoint"

describe Lyre::Transcription do
  let(:audio) { "OggS\x00\xFF\r\n--".b }

  after { @endpoint&.stop }

  def serve(answer)
    @endpoint = SpeechEndpoint.new(answer)
  end

  def speech(url: @endpoint.url, key: nil, timeout: 5)
    Lyre::Config::Speech.new(url:, key:, model: "org/whisper", timeout:)
  end

  def transcribe(answer = SpeechEndpoint.text("Hello."), content_type: "audio/ogg", **)
    serve(answer)
    Lyre::Transcription.call(speech(**), audio, content_type:)
  end

  def reason(...) = transcribe(...).reason

  def request(...)
    transcribe(...)
    @endpoint.requests.fetch(0)
  end

  describe ".call" do
    it "sends nothing for audio of another type" do
      result = transcribe(content_type: "audio/flac")

      assert_equal(["only Ogg and M4A audio can be turned into text", []], [result.reason, @endpoint.requests])
    end

    it "says when the endpoint refuses, with its message in one line" do
      answer = SpeechEndpoint.answer(400, "{\"error\":{\"message\":\"bad\\nfile\"}}")

      assert_equal("the speech endpoint refused it with status 400: bad file", reason(answer))
    end

    it "says when the endpoint refuses with a message that is a text" do
      answer = SpeechEndpoint.answer(404, "{\"error\":\"File Not Found\"}")

      assert_equal("the speech endpoint refused it with status 404: File Not Found", reason(answer))
    end

    it "says when the endpoint refuses without a message" do
      answer = SpeechEndpoint.answer(502, "<html>")

      assert_equal("the speech endpoint refused it with status 502", reason(answer))
    end

    ["not JSON", "[]", "{}", "{\"text\":1}"].each do |body|
      it "says when the answer is #{body}" do
        answer = SpeechEndpoint.answer(200, body)

        assert_equal("the speech endpoint didn't answer with a text", reason(answer))
      end
    end

    it "says when nothing was heard" do
      assert_equal("nothing was heard", reason(SpeechEndpoint.text(" \n")))
    end

    it "sends the audio as it came, with the model, as a form" do
      sent = request

      assert_equal(
        [
          "/v1/audio/transcriptions",
          {"model" => "org/whisper", "response_format" => "json"},
          "voice.ogg",
          "audio/ogg",
          audio
        ],
        [sent.path, sent.fields, sent.file_name, sent.file_type, sent.audio]
      )
    end

    it "names M4A audio as such" do
      assert_equal("voice.m4a", request(content_type: "audio/mp4").file_name)
    end

    it "sends the key" do
      assert_equal("Bearer hunter2", request(key: "hunter2").authorization)
    end

    it "sends no key when there is none" do
      assert_nil(request.authorization)
    end

    it "returns the text without the space around it" do
      assert_equal("Grüße", transcribe(SpeechEndpoint.text(" Grüße\n")).text)
    end

    it "limits the whole wait, also while the answer trickles in" do
      trickle = lambda do |stream|
        20.times do
          stream.write(" ")
          sleep(0.05)
        end

      rescue Errno::EPIPE, Errno::ECONNRESET
        nil
      ensure
        stream.close
      end

      assert_equal("the speech endpoint didn't answer in time", reason([200, {}, trickle], timeout: 0.2))
    end

    it "limits the length of the answer" do
      answer = SpeechEndpoint.text("a" * Lyre::Transcription::MAX_ANSWER_BYTES)

      assert_equal("the speech endpoint's answer is too long", reason(answer))
    end

    it "says when the endpoint is too slow to answer" do
      answer = -> { sleep(0.5) && SpeechEndpoint.text("late") }

      assert_equal("the speech endpoint didn't answer in time", reason(answer, timeout: 0.1))
    end

    it "says when the endpoint can't be reached" do
      closed = TCPServer.new("127.0.0.1", 0)
      url = "http://127.0.0.1:#{closed.addr[1]}/v1"
      closed.close

      result = Lyre::Transcription.call(speech(url:), audio, content_type: "audio/ogg")

      assert_equal("the speech endpoint can't be reached", result.reason)
    end

    it "sends nothing for a plain http url to the environment's proxy" do
      serve(SpeechEndpoint.text("Hello."))
      proxy = @endpoint.url.delete_suffix("/v1")

      Environment.with_proxy(proxy) do
        Lyre::Transcription.call(speech(url: "http://speech.internal/v1"), audio, content_type: "audio/ogg")
      end

      assert_empty(@endpoint.requests)
    end

    it "tells the environment's proxy only the host of an https url" do
      proxy = TCPServer.new("127.0.0.1", 0)
      first_line = Thread.new do
        client = proxy.accept
        proxy.close
        client.gets.tap { client.close }
      end

      Environment.with_proxy("http://127.0.0.1:#{proxy.addr[1]}") do
        Lyre::Transcription.call(speech(url: "https://speech.internal/v1"), audio, content_type: "audio/ogg")
      end

      assert_equal("CONNECT speech.internal:443 HTTP/1.1\r\n", first_line.value)
    end
  end
end
