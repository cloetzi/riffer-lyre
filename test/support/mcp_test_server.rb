# frozen_string_literal: true

require "json"
require "mcp"
require "puma"
require "puma/server"
require "rack"
require "stringio"

class McpTestServer
  Request = Data.define(:verb, :headers, :body)

  def self.json_rpc(request, **answer)
    body = JSON.generate(jsonrpc: "2.0", id: request.body["id"], **answer)
    [200, {"content-type" => "application/json"}, [body]]
  end

  def self.modern(answers: {}, &)
    new(stateless: true, answers:, &)
  end

  def self.legacy(answers: {}, &)
    method_not_found = -> (request) { json_rpc(request, error: {code: -32_601, message: "Method not found"}) }
    new(stateless: false, answers: {"server/discover" => method_not_found, **answers}, &)
  end

  def initialize(stateless:, answers:)
    mcp = MCP::Server.new(name: "test", version: "1.0")
    yield(mcp)
    @transport = MCP::Server::Transports::StreamableHTTPTransport.new(mcp, stateless:)
    @answers = answers
    @requests = []
    @mutex = Mutex.new
    @puma = Puma::Server.new(self, nil, log_writer: Puma::LogWriter.null)
    @port = @puma.add_tcp_listener("127.0.0.1", 0).addr[1]
    @puma.run
  end

  def url = "http://127.0.0.1:#{@port}/mcp"

  def requests
    @mutex.synchronize { @requests.dup }
  end

  def call(env)
    payload = env["rack.input"].read
    body = JSON.parse(payload) unless payload.empty?
    request = Request.new(verb: env["REQUEST_METHOD"], headers: headers(env), body:)
    @mutex.synchronize { @requests << request }
    answer = @answers[body["method"]] if body
    return answer.call(request) if answer

    @transport.call(env.merge("rack.input" => StringIO.new(payload)))
  end

  def stop
    @transport.close
    @puma.stop(true)
  end

  private

  def headers(env)
    env
      .select { |name, _value| name.start_with?("HTTP_") }
      .to_h { |name, value| [name.delete_prefix("HTTP_").downcase.tr("_", "-"), value] }
  end
end
