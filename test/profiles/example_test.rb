# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "support/mcp_test_server"
require "support/profile_folder"
require "support/scripted_provider"

describe "profiles/example" do
  let(:profiles) { File.expand_path("../../profiles", __dir__) }
  let(:called) { Queue.new }
  let(:notes) { McpTestServer.legacy { |mcp| define_tool(mcp, "search_notes", "Buy a tent") } }
  let(:calendar) { McpTestServer.modern { |mcp| define_tool(mcp, "list_events", "Friday: hike") } }
  let(:profile) { ProfileFolder.new }

  after do
    [notes, calendar].each(&:stop)
    ScriptedProvider.unregister
    profile.remove
  end

  def define_tool(mcp, name, answer)
    tool_calls = called
    mcp.define_tool(name:, description: name, input_schema: {type: "object"}) do
      tool_calls << name
      MCP::Tool::Response.new([{type: "text", text: answer}])
    end
  end

  def copy_profile
    urls = {"notes" => notes.url, "calendar" => calendar.url}
    FileUtils.cp_r("#{profiles}/.", File.dirname(profile.path))
    %w[../_shared/settings.json .riffer/settings.json].each do |file|
      settings = JSON.parse(File.read(File.join(profile.path, file)))
      settings["model"] = "scripted/example" if settings.key?("model")
      settings.dig("mcp", "servers").each { |name, server|
        server.update("url" => urls.fetch(name), "insecure_http" => true)
      }
      profile.write(file, JSON.generate(settings))
    end
  end

  it "passes lyre check without notes about provider keys" do
    folder = File.join(profiles, "example")
    out = StringIO.new
    status = Lyre::CLI.start(
      ["check", folder],
      input: StringIO.new,
      out:,
      err: StringIO.new,
      env: {"CALENDAR_KEY" => "x"}
    )

    assert_equal([0, "#{folder} is valid\n"], [status, out.string])
  end

  it "answers a question with a tool from an old and a new MCP server" do
    copy_profile
    ScriptedProvider.answer_with(
      {tool_calls: [{name: "calendar__list_events", arguments: {}}, {name: "notes__search_notes", arguments: {}}]},
      {content: "Hike on Friday, so buy a tent."}
    )
    out = StringIO.new
    env = {**ScriptedProvider::ENVIRONMENT, "CALENDAR_KEY" => "x"}
    arguments = ["ask", "--dev", profile.path, "Plan my week."]
    status = Lyre::CLI.start(arguments, input: StringIO.new, out:, err: StringIO.new, env:)

    assert_equal(
      [0, "Hike on Friday, so buy a tent. \n", %w[list_events search_notes]],
      [status, out.string, Array.new(called.size) { called.pop }.sort]
    )
  end
end
