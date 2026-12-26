# frozen_string_literal: true

class Lyre::State::Conversations
  def initialize(sessions, settings:, fingerprint:, clock:)
    @sessions = sessions
    @settings = settings
    @fingerprint = fingerprint
    @clock = clock
    @mutex = Mutex.new
    @unreviewed = sessions.unreviewed_episodes
    @episodes = sessions.conversations.to_h { |id| [id, build(id)] }
  end

  def episodes(id)
    @mutex.synchronize { @episodes[id] ||= build(id) }
  end

  def unreviewed = @mutex.synchronize { @unreviewed.dup }

  def close_quiet
    all.select { |episodes| episodes.over == "quiet" }.each { |episodes| episodes.close("quiet") }
  end

  def next_quiet_at = all.filter_map(&:quiet_at).min

  def mark_reviewed(episode, outcome)
    recorded_at = Lyre::State::Transcript.timestamp(@clock.call)
    @sessions.append(episode.id, Lyre::State::Review.new(outcome:, recorded_at:))
    @mutex.synchronize { @unreviewed.delete(episode) }
  end

  private

  def all = @mutex.synchronize { @episodes.values }

  def build(id)
    Lyre::State::Episodes.new(
      id,
      sessions: @sessions,
      settings: @settings,
      fingerprint: @fingerprint,
      clock: @clock,
      closed: -> (episode) { @mutex.synchronize { @unreviewed << episode } }
    )
  end
end
