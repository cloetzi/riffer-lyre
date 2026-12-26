# frozen_string_literal: true

class Lyre::State::Conversations
  def initialize(sessions, settings:, fingerprint:, clock:)
    @sessions = sessions
    @settings = settings
    @fingerprint = fingerprint
    @clock = clock
    @mutex = Mutex.new
    @unreviewed = sessions.unreviewed_episodes
    # @type var news: Hash[String, Lyre::State::News]
    news = {}
    @news = news
    # @type var offers: Hash[String, Lyre::State::Offers]
    offers = {}
    @offers = offers
    @episodes = sessions.conversations.to_h { |id| [id, build(id)] }
  end

  def episodes(id)
    @mutex.synchronize { @episodes[id] ||= build(id) }
  end

  def unreviewed
    all = @mutex.synchronize { @unreviewed.dup }
    all.partition { |episode| episodes(episode.conversation).awaited == episode }.flatten
  end

  def awaited(id) = (unreviewed & [episodes(id).awaited]).first

  def close_quiet
    all.select { |episodes| episodes.over == "quiet" }.each { |episodes| episodes.close("quiet") }
  end

  def next_quiet_at = all.filter_map(&:quiet_at).min

  def news(id)
    @mutex.synchronize { @news[id] ||= load_news(id) }
  end

  def offers(id)
    @mutex.synchronize { @offers[id] ||= Lyre::State::Offers.new(@sessions, @sessions.offers(id), clock: @clock) }
  end

  def mark_reviewed(episode, outcome, lines)
    review = save_review(episode, outcome, lines)
    news(episode.conversation).add(episode, review) if lines.any?
    @mutex.synchronize { @unreviewed.delete(episode) }
  end

  def erased(ids)
    all.each { |episodes| episodes.erased if ids.include?(episodes.id) }
    unreviewed = @sessions.unreviewed_episodes
    @mutex.synchronize do
      @news.each { |id, news| news.replace(@sessions.untold_reviews(id)) }
      @offers.each { |id, offers| offers.replace(@sessions.offers(id)) }
      @unreviewed = unreviewed
    end
  end

  private

  def all = @mutex.synchronize { @episodes.values }

  def load_news(id)
    Lyre::State::News.new(@sessions.untold_reviews(id)) { |episode, review| save_review(episode, review.outcome, []) }
  end

  def save_review(episode, outcome, lines)
    recorded_at = Lyre::State::Transcript.timestamp(@clock.call)
    review = Lyre::State::Review.new(outcome:, lines:, recorded_at:)
    @sessions.append(episode.id, review)
    review
  end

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
