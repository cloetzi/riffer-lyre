# frozen_string_literal: true

module Lyre::Channel
  Message = Data.define(:channel, :room, :sender, :text, :id, :sent_at)
end
