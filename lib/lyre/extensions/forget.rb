# frozen_string_literal: true

module Lyre::Extensions::Forget
  PROMPT = <<~TEXT
    # Forgetting

    Only the tool "forget" can delete something. When the owner asks you to forget something, call it at once. Never say that you removed or forgot something without it.
  TEXT

  def self.load(_profile, _settings)
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      forgetting = episode&.forgetting
      call(episode, forgetting) if episode && forgetting
    end

    [loaded, []]
  end

  def self.call(episode, forgetting)
    Riffer::Rig.extension("forget") do |rig|
      rig.prompt(:forget) { PROMPT }
      rig.tool(Lyre::Forgetting::Tool.build(episode, forgetting))
    end
  end
end
