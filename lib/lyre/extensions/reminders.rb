# frozen_string_literal: true

module Lyre::Extensions::Reminders
  PROMPT = <<~TEXT
    # Reminders

    Only the tool "reminders" can remind the owner of something or check in with them later. Never say that you will unless it answered "Done".
  TEXT
  OFFER_PROMPT = <<~TEXT
    When the owner asks for a reminder, use the action "add". When they only mention something ahead that matters to them, such as an interview, a trip, a deadline or a habit they want to start, first call "reminders" with the action "offer", then answer. Lyre asks them itself whether to check in, so you don't.
  TEXT

  def self.load(_profile, settings)
    on = Lyre::Config.channels(settings).any? && Lyre::Config.chat_jobs?(settings)
    offers = Lyre::Config.check_in_offers?(settings)
    loaded = Lyre::Extensions::Loaded.new({}) { |_mcp, episode| call(episode, offers:) if episode && on }
    [loaded, []]
  end

  def self.call(episode, offers:)
    Riffer::Rig.extension("reminders") do |rig|
      rig.prompt(:reminders) { offers ? PROMPT + OFFER_PROMPT : PROMPT }
      rig.tool(Lyre::Reminders::Tool.build(episode, offers:))
    end
  end
end
