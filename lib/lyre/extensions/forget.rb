# frozen_string_literal: true

module Lyre::Extensions::Forget
  def self.load(_profile, _settings)
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      forgetting = episode&.forgetting
      call(episode, forgetting) if episode && forgetting
    end

    [loaded, []]
  end

  def self.call(episode, forgetting)
    Riffer::Rig.extension("forget") { |rig| rig.tool(Lyre::Forgetting::Tool.build(episode, forgetting)) }
  end
end
