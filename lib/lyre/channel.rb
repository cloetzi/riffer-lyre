# frozen_string_literal: true

require "digest"

module Lyre::Channel
  Message = Data.define(:channel, :room, :sender, :text, :id, :sent_at)

  def self.conversation_id(channel, room) = "#{channel}-#{Digest::SHA256.hexdigest(room)}"
end
