# frozen_string_literal: true

module Lyre::Quote
  extend self

  SHORTEST = 8
  NOT_SAID = /[^[:alnum:]\p{M}]/

  def problem(quote, entries)
    wanted = plain(quote)
    said = Lyre::State::Transcript.messages_in(entries).map(&:message).select { |message|
      message.fetch(:source) == "owner"
    }
    texts = said.map { |message| plain(message[:said] || Riffer::Messages::Base.from_hash(message).content) }
    return if !wanted.empty? && texts.include?(wanted)
    return "is too short; quote a whole sentence" if wanted.length < SHORTEST

    return if texts.join.include?(wanted)
    "was not said by the owner in this chat"
  end

  def plain(text) = text.scrub.unicode_normalize(:nfc).downcase.gsub(NOT_SAID, "")
end
