# frozen_string_literal: true

class Lyre::State::Offers
  WAITING = "waiting"
  MADE = "made"
  OVER = "over"

  def self.open(offers)
    latest = offers.to_h { |offer| [[offer.episode, offer.kind, offer.name], offer] }
    latest.values.reject { |offer| offer.status == OVER }
  end

  def initialize(sessions, offers, clock:)
    @sessions = sessions
    @offers = Lyre::State::Offers.open(offers)
    @clock = clock
    @mutex = Mutex.new
  end

  def waiting = with_status(WAITING)

  def made = with_status(MADE)

  def add(episode, kind, name)
    save(Lyre::State::Offer.new(episode:, kind:, name:, status: WAITING, recorded_at: timestamp))
  end

  def make(offer) = save(offer.with(status: MADE, recorded_at: timestamp))

  def finish(offer) = save(offer.with(status: OVER, recorded_at: timestamp))

  private

  def with_status(status) = @mutex.synchronize { @offers.select { |offer| offer.status == status } }

  def save(offer)
    @sessions.append(offer.episode, offer)
    @mutex.synchronize { @offers = Lyre::State::Offers.open([*@offers, offer]) }
  end

  def timestamp = Lyre::State::Transcript.timestamp(@clock.call)
end
