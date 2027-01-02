# frozen_string_literal: true

require "faraday"
require "json"
require "securerandom"
require "uri"

module Lyre::Transcription
  extend self

  Heard = Data.define(:text)
  Unheard = Data.define(:reason)

  class Cut < StandardError
  end

  FILE_NAMES = {"audio/ogg" => "voice.ogg", "audio/mp4" => "voice.m4a"}.freeze
  MAX_ANSWER_BYTES = 200_000

  def call(speech, audio, content_type:)
    name = FILE_NAMES.fetch(content_type, nil)
    return Unheard.new(reason: "only Ogg and M4A audio can be turned into text") unless name

    status, answer = post(speech, audio, name, content_type)
    return Unheard.new(reason: refusal(status, answer)) unless (200..299).cover?(status)

    heard(answer)
  rescue Cut => e
    Unheard.new(reason: e.message)
  rescue Faraday::TimeoutError
    Unheard.new(reason: too_slow)
  rescue Faraday::Error
    Unheard.new(reason: "the speech endpoint can't be reached")
  end

  private

  def post(speech, audio, name, content_type)
    boundary = SecureRandom.hex(16)
    answer = +"".b
    deadline = now + speech.timeout
    response = connection(speech).post("#{speech.url.chomp("/")}/audio/transcriptions") do |request|
      request.headers["authorization"] = "Bearer #{speech.key}" if speech.key
      request.headers["content-type"] = "multipart/form-data; boundary=#{boundary}"
      request.body = form(boundary, speech.model, audio, name, content_type)
      request.options.on_data = proc do |chunk, _size, _env|
        answer << chunk
        raise Cut, "the speech endpoint's answer is too long" if answer.bytesize > MAX_ANSWER_BYTES
        raise Cut, too_slow if now > deadline
      end
    end

    [response.status.to_i, answer.force_encoding(Encoding::UTF_8).scrub]
  end

  def connection(speech)
    Faraday.new(request: {timeout: speech.timeout}) do |connection|
      connection.proxy = nil if URI(speech.url).scheme == "http"
    end
  end

  def form(boundary, model, audio, name, content_type)
    fields = {"model" => model, "response_format" => "json"}.map do |field, value|
      part(boundary, "name=\"#{field}\"", value)
    end

    file = part(boundary, "name=\"file\"; filename=\"#{name}\"\r\nContent-Type: #{content_type}", audio)
    [*fields, file, "--#{boundary}--\r\n"].map(&:b).join
  end

  def part(boundary, disposition, value)
    head = "--#{boundary}\r\nContent-Disposition: form-data; #{disposition}\r\n\r\n"
    [head, value, "\r\n"].map(&:b).join
  end

  def heard(answer)
    parsed = parse(answer)
    text = parsed["text"] if parsed.is_a?(Hash)
    return Unheard.new(reason: "the speech endpoint didn't answer with a text") unless text.is_a?(String)

    stripped = text.scrub.strip
    stripped.empty? ? Unheard.new(reason: "nothing was heard") : Heard.new(text: stripped)
  end

  def refusal(status, answer)
    parsed = parse(answer)
    error = parsed["error"] if parsed.is_a?(Hash)
    message = error.is_a?(Hash) ? error["message"] : error
    reason = "the speech endpoint refused it with status #{status}"
    message.is_a?(String) ? Lyre::OneLine.of("#{reason}: #{message}") : reason
  end

  def parse(answer)
    JSON.parse(answer)
  rescue JSON::ParserError
    nil
  end

  def too_slow = "the speech endpoint didn't answer in time"

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
