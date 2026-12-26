# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/profile_folder"
require "support/scripted_provider"

describe Lyre::CLI::Ask do
  let(:profile) { ProfileFolder.new }

  before { ScriptedProvider.answer_with({content: "Hello."}) }

  after do
    ScriptedProvider.unregister
    profile.remove
  end

  def write_settings(servers: {})
    servers = servers.transform_values { |server| {"insecure_http" => true, **server} }
    profile.write_settings({"model" => "scripted/model", "mcp" => {"servers" => servers}})
  end

  def ask
    env = ScriptedProvider::ENVIRONMENT
    out = StringIO.new
    err = StringIO.new
    status = Lyre::CLI::Ask.call(Lyre::Profile.new(profile.path), "Hello?", dev: true, out:, err:, env:)
    [status, out.string, err.string]
  end

  def fingerprint = "fingerprint #{Lyre::Config.read(Lyre::Profile.new(profile.path)).fingerprint}\n"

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

    it "returns 130 when Ctrl-C comes before the question is asked" do
      write_settings
      ScriptedProvider.register { raise Interrupt }

      assert_equal([130, "", fingerprint], ask)
    end
  end
end
