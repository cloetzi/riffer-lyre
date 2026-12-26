# frozen_string_literal: true

module Lyre::Printable
  HIDDEN = /[[:cntrl:]&&[^\n]]|[\u202A-\u202E\u2066-\u2069]/

  def self.of(text) = text.scrub.gsub(HIDDEN, "")
end
