# frozen_string_literal: true

module OfferedEpisode
  def self.build(folder, learned: folder.learned, source: "owner", now: Time.at(0), run_ruby: nil, chat: nil)
    Lyre::Extensions::Episode.new(
      id: "a",
      sessions: folder.sessions,
      learned:,
      source: -> { source },
      clock: -> { now },
      run_ruby:,
      chat:
    )
  end

  def self.chat(
    sending: nil,
    forgetting: nil,
    offers: nil,
    told: [],
    asked: {},
    approve: Lyre::Mcp::AskingServer::NOBODY
  )
    Lyre::Extensions::Chat.new(
      conversation: "room",
      sending:,
      forgetting:,
      note: -> (_started) { },
      offers:,
      tell: told.method(:<<).to_proc,
      ask: -> (text, yes) { asked[text] = yes },
      approve:,
      show: -> (message) { message }
    )
  end
end
