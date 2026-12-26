# frozen_string_literal: true

module OfferedEpisode
  def self.build(folder, learned: folder.learned, offers: nil, source: "owner", now: Time.at(0), told: [])
    Lyre::Extensions::Episode.new(
      id: "a",
      sessions: folder.sessions,
      learned:,
      note: -> (_started) { },
      offers:,
      source: -> { source },
      clock: -> { now },
      tell: told.method(:<<).to_proc
    )
  end
end
