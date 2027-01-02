# frozen_string_literal: true

Lyre::Extensions::Chat = Data.define(
  :conversation,
  :sending,
  :forgetting,
  :note,
  :offers,
  :tell,
  :ask,
  :approve,
  :show
)
