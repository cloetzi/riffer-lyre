# frozen_string_literal: true

module Lyre::Mcp::Redaction
  REPLACEMENT = "[secret]"

  def self.call(text, secrets)
    longest_first = secrets.sort_by { |secret| -secret.bytesize }
    pattern = Regexp.union(longest_first.map { |secret| raw_or_percent_encoded(secret) })
    text.b.gsub(pattern, REPLACEMENT).force_encoding(Encoding::UTF_8)
  end

  def self.raw_or_percent_encoded(secret)
    bytes = secret.b.strip.unpack1("H*").to_s.scan(/../).map do |hex|
      raw = hex == "20" ? "[ +]" : "\\x#{hex}"
      "(?:#{raw}|%(?i:#{hex}))"
    end

    Regexp.new(bytes.join, Regexp::NOENCODING)
  end

  private_class_method :raw_or_percent_encoded
end
