# frozen_string_literal: true

require "fileutils"
require "support/profile_folder"
require "support/scripted_provider"
require "support/time_stamps"
require "tmpdir"

class ConversationFolder
  SETTINGS = Lyre::Config::Episodes.new(idle_hours: 4, carry_messages: 6, max_tokens: 24_000)

  attr_reader :sessions, :media, :learned, :eraser, :last_runs, :approvals, :dir
  attr_accessor :now

  def initialize(settings = {}, mcp_url: nil, allow: ["*"], ask: [])
    @now = Time.at(0)
    @profile = ProfileFolder.new
    @dir = Dir.mktmpdir
    writes = Lyre::State::WriteLock.new(@dir)
    @sessions = Lyre::State::Sessions.new(FileUtils.mkdir_p(File.join(@dir, "runtime/sessions")).first, writes)
    @media = Lyre::State::Media.new(FileUtils.mkdir_p(File.join(@dir, "runtime/media")).first, writes)
    @learned = Lyre::State::Learned.new(File.join(@dir, "learned"), writes, clock: -> { @now })
    @last_runs = Lyre::State::LastRuns.new(File.join(@dir, Lyre::State::LastRuns::FILE), writes)
    @eraser = Lyre::State::Eraser.new(@dir, writes)
    @approvals = Lyre::State::Approvals.new(File.join(@dir, Lyre::State::Approvals::FILE), writes)
    server = {"url" => mcp_url, "insecure_http" => true, "tools" => {"allow" => allow, "ask" => ask}}
    servers = mcp_url ? {"server" => server} : {}
    @profile.write("AGENTS.md", "Be terse.")
    @profile.write_settings("model" => "scripted/model", "mcp" => {"servers" => servers}, **settings)
  end

  def open(id: "room")
    open_agent { |agent| yield(conversation(agent, id:)) }
  end

  def conversation(agent, id: "room", episodes: episodes_for(agent, id), forgetting: self.forgetting())
    Lyre::Conversation.new(
      agent:,
      episodes:,
      learned:,
      forgetting:,
      news: news(id),
      offers: offers(id),
      approvals:,
      photos: photos(shown: agent.images?),
      files: Lyre::SentFiles.new(episodes, media),
      read_file: nil,
      clock: -> { @now }
    )
  end

  def episodes_for(agent, id = "room")
    conversations(agent.episodes, agent.fingerprint).episodes(id)
  end

  def conversations(
    settings = Lyre::Config::Episodes.new(idle_hours: 4, carry_messages: 6, max_tokens: 24_000),
    fingerprint = ""
  )
    Lyre::State::Conversations.new(sessions, media:, settings:, fingerprint:, clock: -> { @now })
  end

  def photos(shown: true) = Lyre::Photos.new(media, shown:)

  def forgetting(conversations = self.conversations()) = Lyre::Forgetting.new(eraser, conversations)

  def kept_conversations = @kept_conversations ||= conversations

  def news(id = "room") = kept_conversations.news(id)

  def offers(id = "room") = kept_conversations.offers(id)

  def background = Lyre::Background.new(conversations, [], clock: -> { @now }, log: -> (_line) { })

  def attachments(id = "room", conversations = kept_conversations, images: true, speech: nil, sandbox: nil, &fetch)
    fetch ||= -> (reference, _stopped) { "GIF89a of #{reference}".b }
    files = Lyre::SentFiles.new(conversations.episodes(id), media)
    Lyre::Attachments.new(id, conversations, images:, speech:, files:, sandbox:, &fetch)
  end

  def write_instructions(text) = @profile.write("AGENTS.md", text)

  def write_skill(name) = @profile.write_skill(name)

  def open_agent(&)
    profile = Lyre::Profile.new(@profile.path)
    env = ScriptedProvider::ENVIRONMENT
    Lyre::Agent.open(profile, env:, clock: Lyre::CLI::Ask::CLOCK, allow_writable: true, &)
  end

  def self.texts(messages)
    messages.map { |message| TimeStamps.remove(Riffer::Messages::Base.from_hash(message).content).strip }
  end

  def episodes(id = "room")
    by_id = sessions.list.to_h { |header| [header.id, sessions.read(header.id)] }
    latest = sessions.latest_episode(id)
    chain = Enumerator.produce(latest) { |episode| by_id.fetch(episode.previous).fetch(1) if episode.previous }
    chain.take_while(&:itself).reverse.map { |episode| messages(by_id.fetch(episode.id)) }
  end

  def said(id = "room")
    messages = episodes(id).flatten.reject { |message| message.fetch(:source) == "lyre" || message[:carried] }
    ConversationFolder.texts(messages)
  end

  def lines(id = "room") = entries(id).grep(Lyre::State::Line).map(&:text)

  def entries(id = "room") = sessions.read(sessions.latest_episode(id).id)

  def remove
    @profile.remove
    FileUtils.remove_entry(@dir)
  end

  private

  def messages(entries)
    Lyre::State::Transcript.standing(entries).grep(Riffer::Rig::Stores::MessageEntry).map(&:message)
  end
end
