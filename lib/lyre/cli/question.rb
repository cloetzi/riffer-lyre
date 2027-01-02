# frozen_string_literal: true

module Lyre::CLI::Question
  def self.yes?(question, input:, out:)
    out.print("#{question} [y/N] ")
    out.flush
    input.gets.to_s.strip.match?(/\Ay(?:es)?\z/i)
  end
end
