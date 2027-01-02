# frozen_string_literal: true

module Lyre::Extensions::Forget
  PROMPT = <<~TEXT
    # Forgetting

    Only the tool "forget" can delete something. When the owner asks you to forget something, call it at once. Never say that you removed or forgot something without it.
  TEXT

  def self.load(_profile, _settings)
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      chat = episode&.chat
      call(chat) if chat
    end

    [loaded, []]
  end

  def self.call(chat)
    Riffer::Rig.extension("forget") do |rig|
      rig.prompt(:forget) { PROMPT }
      rig.tool(Lyre::Forgetting::Tool.build(chat))
    end
  end
end
