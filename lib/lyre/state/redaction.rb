# frozen_string_literal: true

require "json"

class Lyre::State::Redaction
  DELETED = "[deleted]"
  KEPT = %i[
    at
    call_id
    cause
    channel
    conversation
    created_at
    cwd
    episode
    error_type
    file
    fingerprint
    id
    job
    kind
    media_type
    model
    name
    outcome
    part
    position
    previous
    reason
    recorded_at
    ref
    reference
    reply_to
    riffer_rig_version
    riffer_version
    role
    room
    sender
    sha256
    source
    status
    tool_call_id
    turn
    type
  ]
    .freeze
  SAID = /[[:alnum:]\p{M}]/
  ESCAPED_SPACE = /\\[nrt]/
  JSON_START = /\A\s*[{\[]/

  def initialize(quotes)
    long, short = quotes.partition { |quote| Lyre::Quote.plain(quote).length >= Lyre::Quote::SHORTEST }
    @long = long.map { |quote| Lyre::Quote.plain(quote) }
    @short = Regexp.union(short.map { |quote| whole_words(quote) })
    freeze
  end

  def match?(text) = [text, text.gsub(ESCAPED_SPACE, " ")].uniq.any? { |form| found_in?(form) }

  def line(saved)
    kept = saved[:type] == "offer" ? KEPT - [:name] : KEPT
    saved.to_h { |key, value| [key, kept.include?(key) ? keep(value) : clean(value)] }
  end

  def file(path)
    name = path[Lyre::State::Learned::SKILL_FILE, 1] || path[Lyre::State::Learned::OFFER_FILE, 1]
    name && match?(name) ? path.sub("/#{name}/", "/deleted/") : path
  end

  private

  def keep(value) = value.is_a?(String) ? file(value) : value

  def found_in?(text)
    return true if normal(text).match?(@short)
    return false if @long.empty?

    plain = Lyre::Quote.plain(text)
    @long.any? { |quote| plain.include?(quote) }
  end

  def whole_words(quote)
    words = normal(quote).split(Lyre::Quote::NOT_SAID).reject(&:empty?)
    /(?<!#{SAID})#{words.join("#{Lyre::Quote::NOT_SAID}*")}s?(?!#{SAID})/
  end

  def normal(text) = text.scrub.unicode_normalize(:nfc).downcase

  def clean(value)
    case value
    when Hash
      line(value)
    when Array
      value.map { |item| clean(item) }
    when String
      clean_text(value)
    else
      value
    end
  end

  def clean_text(text)
    inside = text.match?(JSON_START) ? inside_json(text) : nil
    cleaned = clean(inside)
    return JSON.generate(cleaned) unless cleaned == inside

    match?(text) ? DELETED : text
  end

  def inside_json(text)
    JSON.parse(text)
  rescue JSON::ParserError
    nil
  end
end
