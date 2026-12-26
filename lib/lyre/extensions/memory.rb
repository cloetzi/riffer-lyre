# frozen_string_literal: true

module Lyre::Extensions::Memory
  DEFAULT_MAX_CHARS = 4000

  def self.load(_profile, settings)
    off = settings.dig("learning", "memory") == "off"
    max_chars = settings.dig("memory", "max_chars") || DEFAULT_MAX_CHARS
    loaded = Lyre::Extensions::Loaded.new({}) do |_mcp, episode|
      call(episode, max_chars:) if episode && !off
    end

    [loaded, []]
  end

  def self.call(episode, max_chars:)
    Riffer::Rig.extension("memory") do |rig|
      rig.prompt(:memory) do |runtime|
        started = Lyre::Extensions::StartedPrompt.section(:memory, runtime.agent.session.messages)
        started || Lyre::Memory::Facts.show(episode.learned)
      end

      rig.tool(Lyre::Memory::Tool.build(episode, max_chars:))
    end
  end
end
