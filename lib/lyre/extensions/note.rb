# frozen_string_literal: true

module Lyre::Extensions::Note
  def self.load(_profile, _settings)
    [Lyre::Extensions::Loaded.new({}) { |_mcp, episode| call(episode) if episode }, []]
  end

  def self.call(episode)
    Riffer::Rig.extension("note") do |rig|
      rig.prompt(:note) do |runtime|
        Lyre::Extensions::StartedPrompt.section(:note, runtime.agent.session.messages) || episode.note
      end
    end
  end
end
