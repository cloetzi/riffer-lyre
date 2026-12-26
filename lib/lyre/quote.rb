# frozen_string_literal: true

module Lyre::Quote
  extend self

  SHORTEST = 8
  NOT_SAID = /[^[:alnum:]\p{M}]/

  def problem(quote, entries, sources:)
    wanted = plain(quote)
    said = Lyre::State::Transcript.messages_in(entries).map(&:message).select { |message|
      sources.include?(message.fetch(:source))
    }
    texts = said.map { |message| plain(message[:said] || Riffer::Messages::Base.from_hash(message).content) }
    return if !wanted.empty? && texts.include?(wanted)
    return "is too short; quote a whole sentence" if wanted.length < SHORTEST

    return if texts.join.include?(wanted)
    "was not said by #{sources.join(" or ")} in this chat"
  end

  def plain(text) = text.scrub.unicode_normalize(:nfc).downcase.gsub(NOT_SAID, "")
end
