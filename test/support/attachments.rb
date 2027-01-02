# frozen_string_literal: true

module Attachments
  def self.photo(reference = "mxc://photo", kind: "photo", size: 10, sha256: nil)
    Lyre::Attachment.new(kind:, media_type: "image/jpeg", size:, filename: nil, reference:, sha256:)
  end

  def self.file(filename = "orders.csv", reference: "mxc://file", size: 10, sha256: nil)
    Lyre::Attachment.new(kind: "file", media_type: "text/csv", size:, filename:, reference:, sha256:)
  end
end
