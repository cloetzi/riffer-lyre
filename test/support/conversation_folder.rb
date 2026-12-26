# frozen_string_literal: true

require "fileutils"
require "support/profile_folder"
require "support/scripted_provider"
require "tmpdir"

class ConversationFolder
  attr_reader :sessions

  def initialize(mcp_url: nil)
    @profile = ProfileFolder.new
    @dir = Dir.mktmpdir
    @sessions = Lyre::State::Sessions.new(@dir)
    server = {"url" => mcp_url, "insecure_http" => true, "tools" => {"allow" => ["*"]}}
    servers = mcp_url ? {"server" => server} : {}
    @profile.write("AGENTS.md", "Be terse.")
    @profile.write_settings("model" => "scripted/model", "mcp" => {"servers" => servers})
  end

  def open(id: "room")
    profile = Lyre::Profile.new(@profile.path)
    env = ScriptedProvider::ENVIRONMENT
    Lyre::Agent.open(profile, env:, clock: -> { 0.0 }, allow_writable: true) do |agent|
      yield(Lyre::Conversation.new(id:, agent:, sessions:, clock: -> { Time.at(0) }))
    end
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
