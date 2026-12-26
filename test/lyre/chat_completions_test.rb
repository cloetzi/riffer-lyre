# frozen_string_literal: true

require "test_helper"
require "support/chat_endpoint"
require "support/environment"

describe Lyre::ChatCompletions do
  let(:endpoint) { ChatEndpoint.new(ChatEndpoint.text("Hello.")) }

  after { endpoint.stop }

  def ask(url: endpoint.url, key: nil, options: {}, **)
    provider = Lyre::ChatCompletions.provider(url:, key:, options:).new
    provider.stream_text(prompt: "Hello?", model: "org/qwen:4b", **).to_a
  end

  def request(...)
    ask(...)
    endpoint.requests.fetch(0)
  end

  def try_to_ask(url)
    ask(url:)
  rescue OpenAI::Errors::APIConnectionError
    nil
  end

  describe ".provider" do
    it "streams the answer of the endpoint" do
      deltas = ask.grep(Riffer::StreamEvents::TextDelta).map(&:content)

      assert_equal(["Hello."], deltas)
    end

    it "asks for the model by its name on the endpoint" do
      sent = request

      assert_equal(["/v1/chat/completions", "org/qwen:4b"], [sent.path, sent.body["model"]])
    end

    it "sends the key" do
      assert_equal("Bearer hunter2", request(key: "hunter2").headers["authorization"])
    end

    it "sends no key when there is none" do
      assert_equal("Bearer", request.headers["authorization"].strip)
    end

    it "sends nothing else that the environment sets for the openai gem" do
      variables = {
        "OPENAI_API_KEY" => "hunter2",
        "OPENAI_ADMIN_KEY" => "hunter2",
        "OPENAI_ORG_ID" => "hunter2",
        "OPENAI_PROJECT_ID" => "hunter2"
      }

      refute_includes(Environment.with(variables) { request }.headers.values.join("\n"), "hunter2")
    end

    it "logs nothing when the environment turns on the openai gem's log" do
      _out, err = capture_subprocess_io { Environment.with({"OPENAI_LOG" => "debug"}) { ask } }

      assert_empty(err)
    end

    it "ignores a client that is set up for OpenRouter" do
      Riffer.config.openrouter.client = Object.new

      assert_equal("/v1/chat/completions", request.path)
    ensure
      Riffer.config.openrouter.client = nil
    end

    {off: "none", low: "low", max: "max"}.each do |level, effort|
      it "sends the reasoning level #{level} as the effort #{effort}" do
        body = request(riffer_reasoning_level: level).body

        assert_equal([effort, nil], body.values_at("reasoning_effort", "reasoning"))
      end
    end

    it "adds the options to the request" do
      options = {"chat_template_kwargs" => {"enable_thinking" => false}}

      assert_equal({"enable_thinking" => false}, request(options:).body["chat_template_kwargs"])
    end

    it "sends an option in place of its own field of the same name" do
      body = request(options: {"reasoning_effort" => "minimal"}, riffer_reasoning_level: :low).body

      assert_equal("minimal", body["reasoning_effort"])
    end

    %w[http HTTP].each do |scheme|
      it "sends nothing for a plain #{scheme} url to the environment's proxy" do
        proxy = endpoint.url.delete_suffix("/v1")
        Environment.with_proxy(proxy) { try_to_ask("#{scheme}://notes.internal/v1") }

        assert_empty(endpoint.requests)
      end
    end

    it "tells the environment's proxy only the host of an https url" do
      proxy = TCPServer.new("127.0.0.1", 0)
      first_line = Thread.new do
        client = proxy.accept
        proxy.close
        client.gets.tap { client.close }
      end

      Environment.with_proxy("http://127.0.0.1:#{proxy.addr[1]}") { try_to_ask("https://notes.internal/v1") }

      assert_equal("CONNECT notes.internal:443 HTTP/1.1\r\n", first_line.value)
    end
  end
end
