# frozen_string_literal: true

require "test_helper"
require "support/offered_episode"
require "support/chat_endpoint"
require "support/conversation_folder"
require "support/learned_folder"
require "support/mcp_test_server"
require "support/profile_folder"
require "support/scripted_provider"

describe Lyre::Agent do
  let(:profile) { ProfileFolder.new }
  let(:running) { [] }
  let(:called) { Queue.new }
  let(:greeting) { {name: "greeter__greet", arguments: {}} }

  before { ScriptedProvider.answer_with({content: "Hello."}) }

  after do
    running.each(&:stop)
    ScriptedProvider.unregister
    profile.remove
  end

  def run_server(era = :modern, **)
    tool_calls = called
    server = McpTestServer.public_send(era, **) do |mcp|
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

  def write_settings(urls = {}, **settings)
    servers = urls.transform_values { |url| {"url" => url, "insecure_http" => true, "tools" => {"allow" => ["*"]}} }
    profile.write_settings({"model" => "scripted/model", "mcp" => {"servers" => servers}, **settings})
  end

  def open_agent(allow_writable: true, env: {}, sign_ins: nil, &)
    env = {**ScriptedProvider::ENVIRONMENT, **env}
    Lyre::Agent.open(Lyre::Profile.new(profile.path), env:, clock: -> { 0.0 }, allow_writable:, sign_ins:, &)
  end

  def build_runtime(agent, **) = agent.build_runtime(host: Riffer::Rig::Hosts::Null.new, episode: nil, **)

  def text_sent
    provider = ScriptedProvider.answer_with({content: "Hello."})
    open_agent { |agent| build_runtime(agent).ask("Hello?") }
    provider.calls.first.fetch(:messages).map { |message| message.fetch(:content) }.join("\n")
  end

  def methods_seen(server) = server.requests.map { |request| request.body&.fetch("method") || request.verb }

  describe ".open" do
    it "refuses a profile that Lyre can write to unless told otherwise" do
      write_settings

      assert_raises_with_message(Lyre::Invalid, Lyre::Config::ReadOnly.problem(profile.path)) do
        open_agent(allow_writable: false) { :opened }
      end
    end

    it "refuses a missing key of a role's provider" do
      write_settings("models" => {"review" => {"model" => "mock/big"}})

      assert_raises_with_message(Lyre::Invalid, "model provider \"mock\" has no api_key in the environment") do
        open_agent { :opened }
      end
    end

    it "does not connect to the servers when the mcp extension is disabled" do
      server = run_server
      write_settings({"greeter" => server.url}, "extensions" => {"disabled" => ["mcp"]})
      open_agent(&:missing)

      assert_empty(server.requests)
    end

    it "returns what the block returns" do
      write_settings

      assert_equal(:done, open_agent { :done })
    end

    it "closes the connections after the block" do
      server = run_server(:legacy)
      write_settings({"greeter" => server.url})
      before = open_agent { methods_seen(server) }

      assert_equal([false, "DELETE"], [before.include?("DELETE"), methods_seen(server).last])
    end

    it "closes the connections when the block raises" do
      server = run_server(:legacy)
      write_settings({"greeter" => server.url})
      raised = begin
        open_agent { raise Riffer::Error, "overloaded" }
      rescue Riffer::Error => e
        e.message
      end

      assert_equal(%w[overloaded DELETE], [raised, methods_seen(server).last])
    end
  end

  describe "#fingerprint" do
    it "is the fingerprint of the profile" do
      write_settings
      written = Lyre::Config.read(Lyre::Profile.new(profile.path))

      assert_equal(written.fingerprint, open_agent(&:fingerprint))
    end
  end

  describe "#episodes" do
    it "is what the profile says about episodes" do
      write_settings({}, "episodes" => {"idle_hours" => 8})

      assert_equal(8, open_agent(&:episodes).idle_hours)
    end
  end

  describe "#missing" do
    it "is empty when every server and tool can be used" do
      write_settings

      assert_empty(open_agent(&:missing))
    end

    it "names the servers that could not be reached and the tools that can't be used" do
      write_settings({"greeter" => run_server.url, "down" => "http://127.0.0.1:9/mcp"})

      assert_equal(
        ["MCP server \"down\"", "MCP tool \"say.hi\"", "MCP tool \"say_hi\""],
        open_agent(&:missing).map { |notice| notice[/\AMCP \w+ "[^"]+"/] }
      )
    end

    it "says how to sign in to a server, or that the command has no place for a sign-in" do
      server = {"url" => "https://calendar.example/mcp", "oauth" => {}}
      write_settings("mcp" => {"servers" => {"calendar" => server}})
      sign_ins = Lyre::State::SignIns.new(profile.path, nil)
      needed = "MCP server \"calendar\" needs a sign-in"

      assert_equal(
        [
          ["#{needed}: run \"lyre mcp login calendar\""],
          ["#{needed}, which this command can't use, because it has no state folder"]
        ],
        [open_agent(sign_ins:, &:missing), open_agent(&:missing)]
      )
    end
  end

  describe "#build_runtime" do
    it "gives the model provider a key that is in a file" do
      profile.write("key", "hunter2\n")
      write_settings("model" => "anthropic/claude-sonnet-5-6")
      env = {"ANTHROPIC_API_KEY_FILE" => File.join(profile.path, "key")}

      assert_equal("anthropic/claude-sonnet-5-6", open_agent(env:) { |agent| build_runtime(agent).model })
    end

    it "gives the agent its persona" do
      write_settings
      profile.write("AGENTS.md", "Be terse.")

      assert_includes(text_sent, "Be terse.")
    end

    it "leaves out a disabled extension" do
      write_settings("extensions" => {"disabled" => ["persona"]})
      profile.write("AGENTS.md", "Be terse.")

      refute_includes(text_sent, "Be terse.")
    end

    it "gives the agent its skills" do
      write_settings
      profile.write_skill("weekly-plan", description: "Plans a week")

      assert_includes(text_sent, "Plans a week")
    end

    it "sends the options of a provider and the results of tools" do
      server = run_server
      endpoint = ChatEndpoint.new(ChatEndpoint.tool_call("greeter__greet"), ChatEndpoint.text("Greeted."))
      local = {"url" => endpoint.url, "insecure_http" => true, "options" => {"top_k" => 20}}
      write_settings({"greeter" => server.url}, "model" => "local/qwen", "providers" => {"local" => local})
      answer = open_agent { |agent| build_runtime(agent).ask("Greet me.").content }
      bodies = endpoint.requests.map(&:body)

      assert_equal(
        ["Greeted.", [20, 20], %w[tool call_1]],
        [
          answer,
          bodies.map { |body| body.fetch("top_k") },
          bodies.last.fetch("messages").last.values_at("role", "tool_call_id")
        ]
      )
    ensure
      endpoint.stop
      Riffer::Providers::Repository.unregister("local")
    end

    it "tells the model the date in the time zone of the profile" do
      dates = %w[Pacific/Kiritimati Pacific/Pago_Pago].map do |timezone|
        write_settings("timezone" => timezone)
        text_sent[/\d{4}-\d\d-\d\d/]
      end

      refute_equal(*dates)
    end

    it "keeps the skills from before an edit" do
      write_settings
      profile.write_skill("greet", body: "Say hello.")
      activation = {name: "skill_activate", arguments: {name: "greet"}}
      provider = ScriptedProvider.answer_with({tool_calls: [activation]}, {content: "Hello."})
      open_agent do |agent|
        runtime = build_runtime(agent)
        profile.write_skill("greet", body: "Say goodbye.")
        runtime.ask("Greet me.")
      end

      told = provider.calls.last.fetch(:messages).to_s

      assert_equal([true, false], ["Say hello.", "Say goodbye."].map { |text| told.include?(text) })
    end

    it "builds runtimes with their own conversations that use the same connections" do
      server = run_server(:legacy)
      write_settings({"greeter" => server.url})
      ScriptedProvider.answer_with(*[{tool_calls: [greeting]}, {content: "Greeted."}].cycle(2))
      ids = open_agent do |agent|
        Array.new(2) { build_runtime(agent) }.each { |runtime| runtime.ask("Greet me.") }.map(&:id)
      end

      seen = methods_seen(server)

      assert_equal([2, 2, 1], [ids.uniq.size, called.size, seen.count("initialize")])
    end

    it "never tells the user or the model a key that a server takes in its url" do
      server = run_server(answers: {"tools/call" => -> (_request) { [500, {}, []] }})
      servers = {"greeter" => server.url, "down" => "http://127.0.0.1:9"}.transform_values do |url|
        {
          "url" => "#{url}/${key}?api_key=${key}",
          "insecure_http" => true,
          "auth" => {"key" => ["GREETER_KEY"]},
          "tools" => {"allow" => ["greet"]}
        }
      end

      write_settings("mcp" => {"servers" => servers})
      provider = ScriptedProvider.answer_with({tool_calls: [greeting]}, {content: "Sorry."})
      missing = open_agent(env: {"GREETER_KEY" => "hunter2"}) do |agent|
        build_runtime(agent).ask("Greet me.")
        agent.missing
      end

      told = provider.calls.last.fetch(:messages).to_s

      assert_equal(
        [true, false],
        [told.include?("#{server.url}/[secret]?api_key=[secret]"), [told, *missing].join.include?("hunter2")]
      )
    end

    it "continues a saved conversation" do
      write_settings
      saved = {id: "a", messages: [{role: "user", content: "Hi"}], model: nil, reasoning: nil, skills: []}

      assert_equal("a", open_agent { |agent| build_runtime(agent, snapshot: saved).id })
    end
  end

  describe "#build_review" do
    let(:folder) { LearnedFolder.new }

    after { folder.remove }

    def build_review(agent)
      episode = OfferedEpisode.build(folder)
      agent.build_review(episode, [Riffer::Rig.extension("own") { |rig| rig.prompt(:own) { "Look back." } }])
    end

    it "asks the model of the role, and the chat's beside it" do
      endpoints = %w[Small. Big.].map { |text| ChatEndpoint.new(*[ChatEndpoint.text(text)] * 2) }
      small, big = endpoints.map { |endpoint| {"url" => endpoint.url, "insecure_http" => true} }
      write_settings(
        "model" => "small/a",
        "reasoning" => "low",
        "models" => {"review" => {"model" => "big/b", "reasoning" => "high"}},
        "providers" => {"small" => small, "big" => big}
      )
      answers = open_agent do |agent|
        runtimes = [build_runtime(agent), build_review(agent)]
        Array.new(2) { runtimes.map { |runtime| runtime.ask("Hello?").content } }
      end

      sent = endpoints.map { |endpoint| endpoint.requests.last.body.values_at("model", "reasoning_effort") }

      assert_equal([[%w[Small. Big.]] * 2, [%w[a low], %w[b high]]], [answers, sent])
    ensure
      endpoints.each(&:stop)
      %w[small big].each { |name| Riffer::Providers::Repository.unregister(name) }
    end
  end

  describe "#rebuild_runtime" do
    it "gives an open conversation the new tools and keeps its persona and messages" do
      write_settings
      profile.write("AGENTS.md", "Be terse.")
      provider = ScriptedProvider.answer_with({content: "Hello."}, {content: "Bye."})
      tool = Lyre::Mcp::Tool.build(
        "a__b",
        "b",
        nil,
        MCP::Client::Tool.new(name: "b", description: "", input_schema: {}),
        timeout: 1,
        max_result: 1
      )
      extension = -> (_episode) { Riffer::Rig.extension("mcp") { |rig| rig.tool(tool) } }
      open_agent do |agent|
        runtime = build_runtime(agent)
        runtime.ask("Hello?")
        agent.rebuild_runtime(runtime, mcp: agent.mcp.with(extension:), episode: nil)
        runtime.ask("Bye?")
      end

      first, second = provider.calls
      system, *messages = ConversationFolder.texts(second.fetch(:messages))

      assert_equal(
        [[], ["a__b"], true, ["Hello?", "Hello.", "Bye?"]],
        [*[first, second].map { |call| call.fetch(:tools).map(&:name) }, system.include?("Be terse."), messages]
      )
    end
  end
end
