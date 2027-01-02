# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/chat_endpoint"
require "support/profile_folder"
require "support/running_sandbox"
require "support/scripted_provider"

describe Lyre::CLI::Ask do
  let(:profile) { ProfileFolder.new }

  before { ScriptedProvider.answer_with({content: "Hello."}) }

  after do
    Riffer::Providers::Repository.unregister("local")
    ScriptedProvider.unregister
    profile.remove
  end

  def write_settings(servers: {})
    servers = servers.transform_values { |server| {"insecure_http" => true, **server} }
    profile.write_settings({"model" => "scripted/model", "mcp" => {"servers" => servers}})
  end

  def write_provider(url)
    providers = {"local" => {"url" => url, "insecure_http" => true}}
    profile.write_settings({"model" => "local/qwen", "providers" => providers})
  end

  def ask
    env = ScriptedProvider::ENVIRONMENT
    out = StringIO.new
    err = StringIO.new
    status = Lyre::CLI::Ask.call(Lyre::Profile.new(profile.path), "Hello?", dev: true, out:, err:, env:)
    [status, out.string, err.string]
  end

  def fingerprint = "fingerprint #{Lyre::Config.read(Lyre::Profile.new(profile.path)).fingerprint}\n"

  describe ".call with a sandbox" do
    let(:sandbox) { RunningSandbox.new }

    after { sandbox.close }

    it "runs Ruby in a workspace that is reset at the end" do
      sandbox.run("other", "1")
      provider = ScriptedProvider.answer_with(
        {tool_calls: [{name: "ruby_eval", arguments: {code: "File.write('x', 'x')"}}]},
        {content: "Done."}
      )
      profile.write_settings("model" => "scripted/model", "sandbox" => {"address" => "127.0.0.1:#{sandbox.port}"})
      status, = ask
      result = provider.calls.last.fetch(:messages).last.fetch(:content)

      assert_equal(
        [0, "=> 1", ["other"]],
        [status, result.lines.last, Dir.children(sandbox.workspaces)]
      )
    end

    it "asks the sandbox for nothing when no Ruby ran" do
      profile.write_settings("model" => "scripted/model", "sandbox" => {"address" => "127.0.0.1:9"})

      assert_equal(0, ask.first)
    end
  end

  describe ".call" do
    it "prints the fingerprint and the answer and returns 0" do
      write_settings

      assert_equal([0, "Hello. \n", fingerprint], ask)
    end

    it "answers without a server that could not be reached and names it on one line" do
      write_settings(servers: {"greeter" => {"url" => "http://127.0.0.1:9/mcp"}})

      status, out, err = ask
      notice = err.delete_prefix(fingerprint)[/\A(MCP server "greeter" could not be connected), .+\n\z/, 1]

      assert_equal([0, "Hello. \n", "MCP server \"greeter\" could not be connected"], [status, out, notice])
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
        [1, "", "example/skills: Skill directory 'weekly' does not match name 'weekly-plan'\n"],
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
      endpoint = ChatEndpoint.new(ChatEndpoint.failure(404, "no model\nqwen"))
      write_provider(endpoint.url)

      assert_equal([1, "", "#{fingerprint}the model failed: Lyre API error (404): no model qwen\n"], ask)
    ensure
      endpoint.stop
    end

    it "names the address of a provider that could not be reached and returns 1" do
      write_provider("http://127.0.0.1:9/v1")
      status, out, err = ask

      assert_equal(
        [1, "", true, true],
        [status, out, err.include?("the model failed: "), err.include?("127.0.0.1:9")]
      )
    end

    it "returns 130 when Ctrl-C comes before the question is asked" do
      write_settings
      providers = [Riffer::Providers::Mock.new]
      ScriptedProvider.register { providers.shift || raise(Interrupt) }

      assert_equal([130, "", fingerprint], ask)
    end
  end
end
