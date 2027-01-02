# frozen_string_literal: true

require "json"
require "mcp"
require "puma"
require "puma/server"
require "rack"
require "stringio"

class McpTestServer
  Request = Data.define(:verb, :headers, :body)

  attr_reader :port

  def self.json_rpc(request, **answer)
    body = JSON.generate(jsonrpc: "2.0", id: request.body["id"], **answer)
    [200, {"content-type" => "application/json"}, [body]]
  end

  def self.modern(answers: {}, port: 0, guard: nil, &)
    new(answers:, port:, guard:, stateless: true, stream_request_notifications: true, listen_keepalive_interval: 0.1, &)
  end

  def self.legacy(answers: {}, port: 0, guard: nil, &)
    method_not_found = -> (request) { json_rpc(request, error: {code: -32_601, message: "Method not found"}) }
    new(answers: {"server/discover" => method_not_found, **answers}, port:, guard:, stateless: false, &)
  end

  def self.define_wait(mcp, events)
    mcp.define_tool(name: "wait", description: "Waits", input_schema: {type: "object"}) do |server_context:|
      events << :started
      sleep(0.01) until server_context.cancelled? || events.closed?
      events << :cancelled if server_context.cancelled?
      MCP::Tool::Response.new([{type: "text", text: "waited"}])
    end
  end

  def initialize(answers:, port:, guard:, **transport_options)
    mcp = MCP::Server.new(name: "test", version: "1.0")
    yield(mcp)
    @transport = MCP::Server::Transports::StreamableHTTPTransport.new(mcp, **transport_options)
    @answers = answers
    @guard = guard
    @requests = []
    @targets = []
    @mutex = Mutex.new
    @puma = Puma::Server.new(self, nil, log_writer: Puma::LogWriter.null)
    @port = @puma.add_tcp_listener("127.0.0.1", port).addr[1]
    @puma.run
  end

  def url = "http://127.0.0.1:#{@port}/mcp"

  def requests
    @mutex.synchronize { @requests.dup }
  end

  def targets
    @mutex.synchronize { @targets.dup }
  end

  def call(env)
    payload = env["rack.input"].read
    refusal = @guard&.call(env.merge("rack.input" => StringIO.new(payload)))
    return refusal if refusal

    body = JSON.parse(payload) unless payload.empty?
    request = Request.new(verb: env["REQUEST_METHOD"], headers: headers(env), body:)
    @mutex.synchronize do
      @requests << request
      @targets << env.values_at("PATH_INFO", "QUERY_STRING")
    end

    answer = @answers[body ? body["method"] : request.verb]&.call(request)
    return answer if answer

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
