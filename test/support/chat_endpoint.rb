# frozen_string_literal: true

require "json"
require "puma"
require "puma/server"

class ChatEndpoint
  Request = Data.define(:path, :headers, :body)

  def self.text(content) = stream({content:}, "stop")

  def self.tool_call(name, arguments = {})
    function = {name:, arguments: JSON.generate(arguments)}
    stream({tool_calls: [{index: 0, id: "call_1", type: "function", function:}]}, "tool_calls")
  end

  def self.failure(status, message)
    [status, {"content-type" => "application/json"}, [JSON.generate(error: {message:})]]
  end

  def self.stream(delta, finish_reason)
    chunk = {id: "1", object: "chat.completion.chunk", created: 0, model: "test"}
    choices = [
      {index: 0, delta: {role: "assistant", **delta}, finish_reason: nil},
      {index: 0, delta: {}, finish_reason:}
    ]
    events = choices.map { |choice| "data: #{JSON.generate(**chunk, choices: [choice])}\n\n" }
    [200, {"content-type" => "text/event-stream"}, [*events, "data: [DONE]\n\n"]]
  end

  private_class_method :stream

  attr_reader :requests

  def initialize(*answers)
    @answers = answers
    @requests = []
    @puma = Puma::Server.new(self, nil, log_writer: Puma::LogWriter.null)
    @port = @puma.add_tcp_listener("127.0.0.1", 0).addr[1]
    @puma.run
  end

  def url = "http://127.0.0.1:#{@port}/v1"

  def call(env)
    headers = env
      .select { |name, _value| name.start_with?("HTTP_") }
      .to_h { |name, value| [name.delete_prefix("HTTP_").downcase.tr("_", "-"), value] }
    @requests << Request.new(path: env["PATH_INFO"], headers:, body: JSON.parse(env["rack.input"].read))
    @answers.shift || ChatEndpoint.failure(400, "no answer left")
  end

  def stop = @puma.stop(true)
end
