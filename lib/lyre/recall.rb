# frozen_string_literal: true

module Lyre::Recall
  extend self

  MAX_CHARACTERS = 6_000
  MAX_EXCERPT = 500
  PIECE = /\S.{0,#{MAX_EXCERPT - 1}}(?!\S)|\S{1,#{MAX_EXCERPT}}/m
  NAMES = {"owner" => "Owner", "model" => "You"}.freeze

  def search(episodes, query, max_results:)
    left = MAX_CHARACTERS
    episodes
      .flat_map { |entries| finds(Lyre::Recall::Said.in(entries), query) }
      .first(max_results)
      .take_while { |find| (left -= find.length) >= 0 }
  end

  private

  def finds(messages, query)
    # @type var shown: Array[Integer]
    shown = []
    (messages.size - 1).downto(0).filter_map do |index|
      next if shown.include?(index) || !query.within?(messages.fetch(index).time)

      around = ([index - 1, 0].max)..(index + 1)
      window = messages[around].to_a
      next unless query.match?(messages.fetch(index).folded, window.map(&:folded))

      shown = around.to_a
      window.map { |message| line(message, query) }.join("\n")
    end
  end

  def line(message, query)
    Lyre::TimeStamp.add("#{NAMES.fetch(message.source)}: #{excerpt(message.text, query)}", message.time)
  end

  def excerpt(text, query)
    return text if text.length <= MAX_EXCERPT

    pieces = text.scan(PIECE).map(&:to_s)
    counts = pieces.map { |piece| query.count(Lyre::Recall::Fold.call(piece)) }
    best = counts.index(counts.max).to_i
    "#{"… " if best.positive?}#{pieces.fetch(best)}#{" …" if best < pieces.size - 1}"
  end
end
