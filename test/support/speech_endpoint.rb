# frozen_string_literal: true

require "json"
require "puma"
require "puma/server"
require "rack"

class SpeechEndpoint
  Request = Data.define(:path, :authorization, :fields, :file_name, :file_type, :audio)

  def self.text(text) = answer(200, JSON.generate(text:))

  def self.answer(status, body) = [status, {"content-type" => "application/json"}, [body]]

  attr_reader :requests

  def initialize(answer)
    @answer = answer
    @requests = []
    @puma = Puma::Server.new(self, nil, log_writer: Puma::LogWriter.null)
    @port = @puma.add_tcp_listener("127.0.0.1", 0).addr[1]
    @puma.run
  end

  def url = "http://127.0.0.1:#{@port}/v1"

  def call(env)
    fields = Rack::Request.new(env).POST()
    file = fields.delete("file")
    @requests <<
      Request.new(
        path: env["PATH_INFO"],
        authorization: env["HTTP_AUTHORIZATION"],
        fields:,
        file_name: file[:filename],
        file_type: file[:type],
        audio: file[:tempfile].read
      )
    @answer.respond_to?(:call) ? @answer.call : @answer
  end

  def stop = @puma.stop(true)
end
