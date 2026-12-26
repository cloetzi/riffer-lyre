# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/chat_endpoint"
require "support/mcp_test_server"
require "support/profile_folder"
require "support/scripted_provider"

describe Lyre::CLI::Ask do
  let(:profile) { ProfileFolder.new }
  let(:running) { [] }
  let(:called) { Queue.new }
  let(:greeting) { {name: "greeter__greet", arguments: {}} }

  before { ScriptedProvider.answer_with({content: "Hello."}) }

  after do
    running.each(&:stop)
    Riffer::Providers::Repository.unregister("local")
    ScriptedProvider.unregister
    profile.remove
  end

  def run_server(era = :modern)
    tool_calls = called
    server = McpTestServer.public_send(era) do |mcp|
      %w[greet say.hi say_hi].each do |name|
        mcp.define_tool(name:, description: "Greets", input_schema: {type: "object"}) do
          tool_calls << name
          MCP::Tool::Response.new([{type: "text", text: "Hello"}])
        end
      end
    end

    running << server
    server
  end

  def write_settings(servers: {}, **settings)
    servers = servers.transform_values { |server| {"insecure_http" => true, **server} }
    profile.write_settings({"model" => "scripted/model", "mcp" => {"servers" => servers}, **settings})
  end

  def ask(env: ScriptedProvider::ENVIRONMENT)
    out = StringIO.new
    err = StringIO.new
    status = Lyre::CLI::Ask.call(Lyre::Profile.new(profile.path), "Hello?", out:, err:, env:)
    [status, out.string, err.string]
  end

  def run_endpoint(*answers, **)
    endpoint = ChatEndpoint.new(*answers)
    running << endpoint
    write_settings("model" => "local/qwen", "providers" => local(endpoint.url), **)
    endpoint
  end

  def local(url) = {"local" => {"url" => url, "insecure_http" => true}}

  def text_sent
    provider = ScriptedProvider.answer_with({content: "Hello."})
    ask
    provider.calls.first.fetch(:messages).map { |message| message.fetch(:content) }.join("\n")
  end

  def fingerprint = "fingerprint #{Lyre::Config.read(Lyre::Profile.new(profile.path)).fingerprint}\n"

  def verbs(server) = server.requests.map(&:verb)

  describe ".call" do
    it "prints the fingerprint and the answer and returns 0" do
      write_settings

      assert_equal([0, "Hello. \n", fingerprint], ask)
    end

    it "answers without a server that could not be reached" do
      write_settings(servers: {"greeter" => {"url" => "http://127.0.0.1:9/mcp"}})

      assert_equal([0, "Hello. \n"], ask.first(2))
    end

    it "names a server that could not be reached on one line" do
      write_settings(servers: {"greeter" => {"url" => "http://127.0.0.1:9/mcp"}})

      assert_match(/\A#{fingerprint}MCP server "greeter" could not be connected, .+\n\z/, ask.last)
    end

    it "answers without the tools that can't be used and names each on one line" do
      write_settings(servers: {"greeter" => {"url" => run_server.url, "tools" => {"allow" => ["say*"]}}})

      notices = %w[say.hi say_hi].map do |name|
        "MCP tool \"#{name}\" of server \"greeter\" was left out: another tool has the same name, \"greeter__say_hi\"\n"
      end

      assert_equal([0, "Hello. \n", [fingerprint, *notices].join], ask)
    end

    it "closes the connections after the answer" do
      server = run_server(:legacy)
      write_settings(servers: {"greeter" => {"url" => server.url}})
      ask

      assert_equal("DELETE", verbs(server).last)
    end

    it "does not connect to the servers when the mcp extension is disabled" do
      server = run_server
      write_settings(:servers => {"greeter" => {"url" => server.url}}, "extensions" => {"disabled" => ["mcp"]})
      ask

      assert_empty(server.requests)
    end

    it "gives the agent the tools of its servers" do
      write_settings(servers: {"greeter" => {"url" => run_server.url, "tools" => {"allow" => ["greet"]}}})
      ScriptedProvider.answer_with({tool_calls: [greeting]}, {content: "Greeted."})
      ask

      assert_equal(["greet"], Array.new(called.size) { called.pop })
    end

    it "answers with a tool through the profile's own provider" do
      servers = {"greeter" => {"url" => run_server.url, "tools" => {"allow" => ["greet"]}}}
      endpoint = run_endpoint(ChatEndpoint.tool_call("greeter__greet"), ChatEndpoint.text("Greeted."), servers:)
      result = ask(env: {})
      tool_message = endpoint.requests.fetch(1).body.fetch("messages").last

      assert_equal(
        [
          [0, "Greeted.\n", fingerprint],
          ["greet"],
          {"role" => "tool", "tool_call_id" => "call_1", "content" => "Hello"}
        ],
        [result, Array.new(called.size) { called.pop }, tool_message]
      )
    end

    it "gives the agent its persona" do
      write_settings
      profile.write("AGENTS.md", "Be terse.")

      assert_includes(text_sent, "Be terse.")
    end

    it "gives the agent its skills" do
      write_settings
      profile.write_skill("weekly-plan", description: "Plans a week")

      assert_includes(text_sent, "Plans a week")
    end

    it "prints a problem with the settings and returns 1" do
      write_settings(
        servers: {
          "greeter" => {
            "url" => "http://localhost/mcp",
            "headers" => {"Authorization" => "Bearer ${key}"},
            "auth" => {"key" => ["GREETER_KEY"]}
          }
        }
      )

      assert_equal([1, "", "server \"greeter\" is missing environment variables: GREETER_KEY\n"], ask)
    end

    it "prints a skill folder that does not match its skill and returns 1" do
      write_settings
      profile.write_skill("weekly", name: "weekly-plan")

      assert_equal(
        [1, "", "#{fingerprint}Skill directory 'weekly' does not match name 'weekly-plan'\n"],
        ask
      )
    end

    it "prints a model failure on one line and returns 1" do
      write_settings
      ScriptedProvider.fail_after("", Riffer::APIError.new("overloaded:\n  try later"))

      assert_equal([1, "", "#{fingerprint}the model failed: overloaded: try later\n"], ask)
    end

    it "prints that the model could not be reached and returns 1" do
      write_settings
      ScriptedProvider.fail_after("", Faraday::ConnectionFailed.new("no route to host"))

      assert_equal([1, "", "#{fingerprint}the model failed: no route to host\n"], ask)
    end

    it "prints why the profile's own provider refused the request and returns 1" do
      endpoint = run_endpoint(ChatEndpoint.failure(404, "no model\nqwen"))
      url = "#{endpoint.url}/chat/completions"

      assert_equal([1, "", "#{fingerprint}the model failed: status=404 url=#{url}: no model qwen\n"], ask(env: {}))
    end

    it "names the address of a provider that could not be reached and returns 1" do
      write_settings("model" => "local/qwen", "providers" => local("http://127.0.0.1:9/v1"))
      failure = "the model failed: Connection error. url=http://127.0.0.1:9/v1/chat/completions\n"

      assert_equal([1, "", "#{fingerprint}#{failure}"], ask(env: {}))
    end

    it "closes the connections when the model fails" do
      server = run_server(:legacy)
      write_settings(servers: {"greeter" => {"url" => server.url}})
      ScriptedProvider.fail_after("", Riffer::Error.new("overloaded"))
      ask

      assert_equal("DELETE", verbs(server).last)
    end

    it "returns 130 when Ctrl-C comes before the question is asked" do
      write_settings
      ScriptedProvider.register { raise Interrupt }

      assert_equal([130, "", fingerprint], ask)
    end
  end
end
