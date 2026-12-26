# frozen_string_literal: true

module Lyre::TimeStamp
  def self.owner_prompt(text, sent_at:, ref:)
    Lyre::Prompt.new(text: add(text, sent_at), source: "owner", ref:, said: text)
  end

  def self.add(text, time) = "#{time.getlocal.strftime("[%a %Y-%m-%d %H:%M]")} #{text}"
end
