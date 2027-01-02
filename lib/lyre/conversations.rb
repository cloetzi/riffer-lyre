# frozen_string_literal: true

class Lyre::Conversations
  # @dynamic learned
  attr_reader :learned

  def initialize(agent, state, clock:, log:)
    @agent = agent
    @clock = clock
    @log = log
    @saved = state.conversations(settings: agent.episodes, fingerprint: agent.fingerprint, clock:)
    state.keep_profile_skills(agent.profile_skills)
    @sessions = state.sessions
    @learned = state.learned(clock:)
    @approvals = state.approvals
    @eraser = state.eraser
    sandbox = agent.sandbox
    @workspaces = Lyre::Workspaces.new(sandbox, @eraser) { @saved.live_workspaces } if sandbox
  end

  def carried(id) = @saved.episodes(id).carried

  def run_ruby_beside_chats = @workspaces&.run_beside_chats

  def background(sources)
    reviews = Lyre::Review::Source.new(
      conversations: @saved,
      sessions: @sessions,
      learned:,
      agent: @agent,
      clock: @clock
    )
    Lyre::Background.new(@saved, [*sources, reviews, @workspaces].compact, clock: @clock, log: @log)
  end

  def start(id, background:, on_turn:, broken:, close_seconds:, sends_files:, &fetch)
    images = @agent.images?
    episodes = @saved.episodes(id)
    files = Lyre::SentFiles.new(episodes, @saved.media) if @workspaces
    conversation = Lyre::Conversation.new(
      agent: @agent,
      episodes:,
      learned:,
      forgetting: Lyre::Forgetting.new(@eraser, @saved, @workspaces),
      news: @saved.news(id),
      offers: @saved.offers(id),
      approvals: @approvals,
      photos: Lyre::Photos.new(@saved.media, shown: images),
      clock: @clock,
      run_ruby: run_ruby_in(episodes, files),
      read_file: (read_file_in(episodes) if sends_files),
      on_turn:
    )
    attachments = Lyre::Attachments.new(
      id,
      @saved,
      images:,
      speech: @agent.speech,
      files:,
      &fetch
    )
    Lyre::Actor.new(conversation, attachments:, background:, log: @log, broken:, close_seconds:)
  end

  private

  def run_ruby_in(episodes, files)
    workspaces = @workspaces
    return unless workspaces

    -> (code, stopped) { workspaces.run(episodes.workspace.to_s, code, files, &stopped) }
  end

  def read_file_in(episodes)
    workspaces = @workspaces
    -> (path, stopped) { workspaces.read(episodes.workspace.to_s, path, &stopped) } if workspaces
  end
end
