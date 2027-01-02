# frozen_string_literal: true

module OfferedEpisode
  def self.build(
    folder,
    learned: folder.learned,
    forgetting: nil,
    offers: nil,
    source: "owner",
    now: Time.at(0),
    told: [],
    asked: {}
  )
    Lyre::Extensions::Episode.new(
      id: "a",
      sessions: folder.sessions,
      learned:,
      forgetting:,
      note: -> (_started) { },
      offers:,
      source: -> { source },
      clock: -> { now },
      tell: told.method(:<<).to_proc,
      ask: -> (text, yes) { asked[text] = yes },
      approve: Lyre::Mcp::AskingServer::NOBODY,
      show: -> (message) { message }
    )
  end
end
