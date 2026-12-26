# frozen_string_literal: true

module Lyre::Silence
  ANSWER = /\A[^[:alnum:]]*NOTHING[^[:alnum:]]*\z/i

  def self.kept?(text) = ANSWER.match?(text)
end
