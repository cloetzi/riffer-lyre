# frozen_string_literal: true

module Lyre::TimeStamp
  def self.owner_prompt(said, sent_at:, ref:, text: said, attachments: [])
    Lyre::Prompt.new(text: add(text, sent_at), source: "owner", ref:, said:, attachments:)
  end

  def self.add(text, time) = "#{time.getlocal.strftime("[%a %Y-%m-%d %H:%M]")} #{text}"
end
