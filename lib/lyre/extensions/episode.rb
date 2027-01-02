# frozen_string_literal: true

Lyre::Extensions::Episode = Data.define(
  :id,
  :sessions,
  :learned,
  :forgetting,
  :note,
  :offers,
  :source,
  :clock,
  :tell,
  :ask,
  :approve,
  :show
)
