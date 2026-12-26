# frozen_string_literal: true

require "fileutils"
require "support/profile_folder"
require "support/scripted_provider"
require "tmpdir"

class ConversationFolder
  attr_reader :sessions

  def initialize(mcp_url: nil, allow: ["*"])
    @profile = ProfileFolder.new
    @dir = Dir.mktmpdir
    @sessions = Lyre::State::Sessions.new(@dir)
    server = {"url" => mcp_url, "insecure_http" => true, "tools" => {"allow" => allow}}
    servers = mcp_url ? {"server" => server} : {}
    @profile.write("AGENTS.md", "Be terse.")
    @profile.write_settings("model" => "scripted/model", "mcp" => {"servers" => servers})
  end

  def open(id: "room")
    open_agent { |agent| yield(conversation(agent, id:)) }
  end

  def conversation(agent, id: "room")
    Lyre::Conversation.new(id:, agent:, sessions:, clock: -> { Time.at(0) })
  end

  def open_agent(&)
    profile = Lyre::Profile.new(@profile.path)
    env = ScriptedProvider::ENVIRONMENT
    Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: true, &)
  end

  def self.texts(messages) = messages.map { |message| Riffer::Messages::Base.from_hash(message).content.strip }

  def said(id = "room")
    messages = sessions.read(id).grep(Riffer::Rig::Stores::MessageEntry).map(&:message)
    ConversationFolder.texts(messages.reject { |message| message.fetch(:source) == "lyre" })
  end

  def remove
    @profile.remove
    FileUtils.remove_entry(@dir)
  end
end
