# frozen_string_literal: true

module Lyre::Channel
  Message = Data.define(:channel, :room, :sender, :text, :id, :sent_at)

  class NotSent < StandardError
  end

  class RoomGone < StandardError
  end
end
