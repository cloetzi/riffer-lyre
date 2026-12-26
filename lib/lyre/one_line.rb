# frozen_string_literal: true

module Lyre::OneLine
  MAX_LENGTH = 300

  def self.of(text)
    text.scrub.gsub(/[[:cntrl:][:space:]]+/, " ").slice(0, MAX_LENGTH).to_s
  end
end
