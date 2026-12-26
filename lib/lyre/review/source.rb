# frozen_string_literal: true

class Lyre::Review::Source
  def initialize(conversations:, sessions:, learned:, agent:, clock:)
    @conversations = conversations
    @sessions = sessions
    @learned = learned
    @agent = agent
    @clock = clock
    freeze
  end

  def due(_now)
    @conversations.unreviewed.map do |episode|
      Lyre::Review.new(
        episode,
        conversations: @conversations,
        sessions: @sessions,
        learned: @learned,
        agent: @agent,
        clock: @clock
      )
    end
  end

  def next_at = nil
end
