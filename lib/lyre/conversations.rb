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
  end

  def carried(id) = @saved.episodes(id).carried

  def background(sources)
    reviews = Lyre::Review::Source.new(
      conversations: @saved,
      sessions: @sessions,
      learned:,
      agent: @agent,
      clock: @clock
    )
    Lyre::Background.new(@saved, [*sources, reviews], clock: @clock, log: @log)
  end

  def start(id, background:, on_turn:, broken:, close_seconds:, sends_files:, &fetch)
    images = @agent.images?
    episodes = @saved.episodes(id)
    files = Lyre::SentFiles.new(episodes, @saved.media)
    conversation = Lyre::Conversation.new(
      agent: @agent,
      episodes:,
      learned:,
      forgetting: Lyre::Forgetting.new(@eraser, @saved),
      news: @saved.news(id),
      offers: @saved.offers(id),
      approvals: @approvals,
      photos: Lyre::Photos.new(@saved.media, shown: images),
      files:,
      read_file: (reader(id) if sends_files),
      clock: @clock,
      on_turn:
    )
    attachments = Lyre::Attachments.new(
      id,
      @saved,
      images:,
      speech: @agent.speech,
      files:,
      sandbox: @agent.sandbox,
      &fetch
    )
    Lyre::Actor.new(conversation, attachments:, background:, log: @log, broken:, close_seconds:)
  end

  private

  def reader(id)
    sandbox = @agent.sandbox
    -> (path, stopped) { sandbox.read(Lyre::Sandbox.workspace(id), path, &stopped) } if sandbox
  end
end
