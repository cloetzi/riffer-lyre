# frozen_string_literal: true

module Lyre::Review::Extension
  INSTRUCTIONS = File.read(File.join(__dir__.to_s, "instructions.md"), encoding: Encoding::UTF_8)
  EARLIER = "This is a later part of the conversation. Your note on the parts before it:"

  def self.call(draft)
    earlier = draft.note
    Riffer::Rig.extension("review") do |rig|
      rig.prompt(:review) { INSTRUCTIONS }
      rig.prompt(:note) { "#{EARLIER}\n\n#{earlier}" } if earlier
      rig.tool(Lyre::Review::NoteTool.build(draft))
    end
  end
end
