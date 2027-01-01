# frozen_string_literal: true

module Attachments
  def self.photo(reference = "mxc://photo", kind: "photo", size: 10, sha256: nil)
    Lyre::Attachment.new(kind:, media_type: "image/jpeg", size:, reference:, sha256:)
  end
end
