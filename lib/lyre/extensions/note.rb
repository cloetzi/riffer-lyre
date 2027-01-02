# frozen_string_literal: true

module Lyre::Extensions::Note
  def self.load(_profile, _settings)
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      chat = episode&.chat
      call(chat) if chat
    end

    [loaded, []]
  end

  def self.call(chat)
    Riffer::Rig.extension("note") do |rig|
      rig.prompt(:note) do |runtime|
        chat.note.call(Lyre::Extensions::StartedPrompt.section(:note, runtime.agent.session.messages))
      end
    end
  end
end
