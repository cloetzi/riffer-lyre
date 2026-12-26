# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "support/agreeing_host"
require "support/chat_endpoint"
require "support/scripted_provider"
require "tmpdir"

describe Lyre::Runtime do
  let(:tmp) { Dir.mktmpdir }
  let(:profile_dir) { File.join(tmp, "profiles", "example") }
  let(:home) { File.join(tmp, "home") }
  let(:host) { AgreeingHost.new }
  let(:mock_key) { {"MOCK_API_KEY" => "x"} }

  before do
    write_settings("model" => "mock/model", "reasoning" => "low")
    write(File.join(profile_dir, "AGENTS.md"), "Be kind.")
  end

  after { FileUtils.remove_entry(tmp) }

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def write_settings(settings)
    write(File.join(profile_dir, ".riffer", "settings.json"), JSON.generate(settings))
  end

  def build(env: mock_key, extensions: [], **)
    config = Lyre::Config.load(Lyre::Profile.new(profile_dir), env:)
    Lyre::Runtime.build(config, cwd: profile_dir, extensions:, host:, env:, **)
  end

  def assert_refused(message, **)
    assert_raises_with_message(Lyre::Invalid, message) { build(**) }
  end

  def questions_when_refused(**)
    assert_raises(Lyre::Invalid) { build(**) }
    host.questions
  end

  def extension(name, &)
    Riffer::Rig.extension(name) { |rig| rig.prompt(name.to_sym, &) }
  end

  def clock
    tool = Class.new(Riffer::Tool)
    tool.identifier("clock")
    tool.description("Tells the time")
    tool.define_method(:call) { |**| text("12:00") }
    Riffer::Rig.extension("clock") { |rig| rig.tool(tool) }
  end

  def system_prompt(runtime)
    prompt = nil
    runtime.on_message { |message| prompt ||= message.content }
    runtime.ask("Hello?")
    prompt
  end

  def assert_child_answers(expected, *ruby_options, env: mock_key)
    FileUtils.mkdir_p(home)
    child_env = {
      "HOME" => home,
      "MOCK_API_KEY" => nil,
      "OPENAI_BASE_URL" => nil,
      "ANTHROPIC_BASE_URL" => nil,
      "AZURE_OPENAI_ENDPOINT" => nil,
      "OPENAI_CUSTOM_HEADERS" => nil
    }.merge(env)
    script = File.expand_path("../support/ask_in_child.rb", __dir__)
    output, = Open3.capture2e(child_env, RbConfig.ruby, "-Ilib", "-Itest", *ruby_options, script, profile_dir)

    assert_equal("#{expected}\n", output)
  end

  describe "ENDPOINT_VARIABLES" do
    it "names what the openai gem reads and every endpoint variable riffer's providers name" do
      sources = Dir[File.join(Gem.loaded_specs.fetch("riffer").full_gem_path, "lib/riffer/providers/**/*.rb")]
      names = sources.flat_map { |source|
        File.read(source).scan(/["']([A-Z0-9_]+_(?:BASE_URL|ENDPOINT|URL|HOST))["']/)
      }

      read_by_openai = %w[OPENAI_BASE_URL OPENAI_CUSTOM_HEADERS]

      assert_equal((read_by_openai + names.flatten).uniq.sort, Lyre::Runtime::ENDPOINT_VARIABLES.sort)
    end
  end

  describe ".build" do
    %w[OPENAI_BASE_URL ANTHROPIC_BASE_URL AZURE_OPENAI_ENDPOINT OPENAI_CUSTOM_HEADERS].each do |name|
      it "refuses to start when #{name} is set" do
        assert_refused(
          "#{name} is set; unset it, because the environment may not decide where conversations are sent",
          env: {**mock_key, name => "https://elsewhere.example"}
        )
      end
    end

    it "refuses to start without the provider's key" do
      assert_refused("model provider \"mock\" has no api_key in the environment", env: {})
    end

    it "does not ask the host for a missing key" do
      assert_empty(questions_when_refused(env: {}))
    end

    it "uses a provider of the profile, without a key in the environment" do
      write_settings("model" => "local/org/qwen:4b", "providers" => {"local" => {"url" => "https://a.example/v1"}})

      assert_equal("local/org/qwen:4b", build(env: {}).model)
    ensure
      Riffer::Providers::Repository.unregister("local")
    end

    it "runs a turn with a tool call through a provider of the profile" do
      endpoint = ChatEndpoint.new(ChatEndpoint.tool_call("clock"), ChatEndpoint.text("Noon."))
      local = {"url" => endpoint.url, "insecure_http" => true, "options" => {"top_k" => 20}}
      providers = {"local" => local}
      write_settings("model" => "local/qwen", "reasoning" => "low", "providers" => providers)
      answer = build(env: {}, extensions: [clock]).ask("Hello?").content
      bodies = endpoint.requests.map(&:body)

      assert_equal(
        ["Noon.", [["low", 20], ["low", 20]], {"role" => "tool", "tool_call_id" => "call_1", "content" => "12:00"}],
        [answer, bodies.map { |body| body.values_at("reasoning_effort", "top_k") }, bodies.last.fetch("messages").last]
      )
    ensure
      endpoint.stop
      Riffer::Providers::Repository.unregister("local")
    end

    it "finds the same class for a provider of the profile on every lookup" do
      write_settings("model" => "local/qwen", "providers" => {"local" => {"url" => "https://a.example/v1"}})
      build(env: {})

      assert_same(*Array.new(2) { Riffer::Providers::Repository.find("local") })
    ensure
      Riffer::Providers::Repository.unregister("local")
    end

    it "uses the model and reasoning of the profile" do
      runtime = build

      assert_equal(["mock/model", "low"], [runtime.model, runtime.reasoning])
    end

    it "stops a turn at the step limit of the profile" do
      write_settings("model" => "scripted/model", "max_steps" => 2)
      call = {content: "Again.", tool_calls: [{name: "clock", arguments: {}}]}
      ScriptedProvider.answer_with(call, call, call)
      response = build(env: ScriptedProvider::ENVIRONMENT).ask("Hello?")

      assert_equal([:max_steps, 2], [response.outcome.reason, response.steps])
    ensure
      ScriptedProvider.unregister
    end

    it "caches the prompts of an anthropic model" do
      write_settings("model" => "anthropic/model")
      runtime = build(env: {"ANTHROPIC_API_KEY" => "x"})

      assert_equal({type: :ephemeral}, runtime.agent.config.model_options[:cache_control])
    end

    it "sends no cache option to another model" do
      refute_includes(build.agent.config.model_options, :cache_control)
    end

    it "ignores a model and reasoning in the environment" do
      runtime = build(env: {**mock_key, "RIFFER_MODEL" => "mock/other", "RIFFER_REASONING" => "max"})

      assert_equal(["mock/model", "low"], [runtime.model, runtime.reasoning])
    end

    it "keeps its settings after an edit to the settings file" do
      runtime = build
      write_settings("model" => "mock/other", "reasoning" => "max")
      runtime.ask("Hello?")

      assert_equal(["mock/model", "low"], [runtime.model, runtime.reasoning])
    end

    it "tells the model that it is Lyre" do
      assert_match(/\AYou are Lyre,/, system_prompt(build))
    end

    it "works in the profile folder" do
      assert_includes(system_prompt(build), "Current working directory: #{profile_dir}\n")
    end

    it "uses the given extensions" do
      assert_includes(system_prompt(build(extensions: [extension("persona") { "Be terse." }])), "Be terse.")
    end

    it "leaves out a disabled extension" do
      write_settings("model" => "mock/model", "extensions" => {"disabled" => ["persona"]})

      refute_includes(system_prompt(build(extensions: [extension("persona") { "Be terse." }])), "Be terse.")
    end

    it "continues a saved conversation" do
      saved = {id: "a", messages: [{role: "user", content: "Hi"}], model: nil, reasoning: nil, skills: []}
      runtime = build(snapshot: saved)

      assert_equal(["a", ["Hi"]], [runtime.id, runtime.agent.session.messages.map(&:content)])
    end

    it "gives the agent no tools of its own" do
      assert_empty(build.agent.tools)
    end

    it "refuses to start with a broken extension" do
      broken = Riffer::Rig.extension("broken") { raise "no such file" }

      assert_refused("extension \"broken\" failed: no such file", extensions: [broken])
    end

    it "refuses a provider whose gem is missing" do
      write_settings("model" => "amazon_bedrock/model")

      assert_refused(
        "Could not load aws-sdk-bedrockruntime. Please ensure that the aws-sdk-bedrockruntime gem is installed.",
        env: {"AWS_REGION" => "x"}
      )
    end

    it "does not offer to install a missing gem" do
      write_settings("model" => "amazon_bedrock/model")

      assert_empty(questions_when_refused(env: {"AWS_REGION" => "x"}))
    end

    it "does not run rig.rb in the home folder" do
      write(File.join(home, ".riffer", "rig.rb"), "abort('ran rig.rb')")

      assert_child_answers("Mock response")
    end

    it "does not run rig.rb in the profile" do
      write(File.join(profile_dir, ".riffer", "rig.rb"), "abort('ran rig.rb')")

      assert_child_answers("Mock response")
    end

    it "does not load the extension of an installed gem" do
      lib = File.join(tmp, "gem", "lib")
      write(File.join(lib, "riffer", "rig", "extension.rb"), "abort('loaded the extension')")

      assert_child_answers("Mock response", "-I#{lib}")
    end

    it "does not read settings.json in the home folder" do
      write(File.join(home, ".riffer", "settings.json"), "not JSON")

      assert_child_answers("Mock response")
    end

    it "does not read auth.json in the home folder" do
      write(File.join(home, ".riffer", "auth.json"), JSON.generate("mock" => {"type" => "api_key", "api_key" => "x"}))

      assert_child_answers("model provider \"mock\" has no api_key in the environment", env: {})
    end
  end

  describe ".rebuild" do
    it "takes the new extensions without the disabled ones, and keeps the conversation" do
      write_settings("model" => "mock/model", "extensions" => {"disabled" => ["persona"]})
      config = Lyre::Config.load(Lyre::Profile.new(profile_dir), env: mock_key)
      runtime = build
      runtime.ask("Hi")
      extensions = [extension("persona") { "Be terse." }, extension("skills") { "Plan." }]
      Lyre::Runtime.rebuild(runtime, config, extensions:)
      runtime.ask("Hello?")
      said = runtime.agent.session.messages.map(&:content).join("\n")

      assert_equal([true, true, false], ["Hi", "Plan.", "Be terse."].map { |text| said.include?(text) })
    end
  end
end
