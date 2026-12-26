# frozen_string_literal: true

module Lyre::Recall::Fold
  def self.call(text)
    text.gsub(/[^[:ascii:]]+/) { |run| run.unicode_normalize(:nfkd).gsub(/\p{Mn}+/, "") }.downcase(:fold)
  end
end
