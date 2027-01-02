# frozen_string_literal: true

module Lyre::Channel
  Message = Data.define(:channel, :room, :sender, :text, :id, :sent_at, :reply_to, :attachments)
  Shown = Data.define(:id, :text)

  class NotSent < StandardError
  end

  class RoomGone < StandardError
  end

  class NotFetched < StandardError
  end

  class AttachmentGone < StandardError
  end

  class AttachmentTooLarge < StandardError
  end
end
