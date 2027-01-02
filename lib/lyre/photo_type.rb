# frozen_string_literal: true

module Lyre::PhotoType
  SIGNATURES = {
    "image/jpeg" => /\A\xFF\xD8\xFF/n,
    "image/png" => /\A\x89PNG\r\n\x1A\n/n,
    "image/gif" => /\AGIF8[79]a/n,
    "image/webp" => /\ARIFF.{4}WEBP/mn
  }.freeze
  OTHER = "application/octet-stream"

  def self.of(bytes)
    SIGNATURES.find { |_type, signature| signature.match?(bytes.b) }&.first || OTHER
  end
end
