# frozen_string_literal: true

class Lyre::Recall::Query
  WORD = /[\p{L}\p{M}\p{N}]+/

  # @dynamic words
  attr_reader :words

  def initialize(words:, first_day:, last_day:)
    @words = Lyre::Recall::Fold.call(words).scan(WORD).map(&:to_s).uniq
    @days = first_day..last_day
    freeze
  end

  def on_any_day = self.class.new(words: @words.join(" "), first_day: nil, last_day: nil)

  def within?(time) = @days.cover?(time.to_date)

  def count(folded) = @words.count { |word| folded.include?(word) }

  def match?(folded, around)
    count(folded).positive? && @words.all? { |word| around.any? { |text| text.include?(word) } }
  end
end
