# frozen_string_literal: true

module Lyre::Extensions::Reminders
  def self.load(_profile, settings)
    on = Lyre::Config.channels(settings).any? && Lyre::Config.chat_jobs?(settings)
    loaded = Lyre::Extensions::Loaded.new({}) { |_mcp, episode| call(episode) if episode && on }
    [loaded, []]
  end

  def self.call(episode)
    Riffer::Rig.extension("reminders") { |rig| rig.tool(Lyre::Reminders::Tool.build(episode)) }
  end
end
