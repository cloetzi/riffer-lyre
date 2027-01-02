# frozen_string_literal: true

class Lyre::Attachments
  Fetched = Data.define(:prompt, :lines)

  MAX_BYTES = 20 * 1024 * 1024
  MOST = 10
  UNREAD = "I can't listen to voice messages or read files yet."
  NO_IMAGES = "My model can't look at photos, so it gets only your words."
  OTHER_TYPE = "I can only look at photos that are JPEG, PNG, GIF or WebP."
  TOO_MANY = "I take only the first #{MOST} attachments of a message.".freeze
  TOO_LARGE = "An attachment is larger than 20 MB, so I didn't take it."
  GONE = "An attachment can't be downloaded any more. Please send it again."

  def initialize(conversation, conversations, images:, &fetch)
    @conversation = conversation
    @conversations = conversations
    @images = images
    @fetch = fetch
  end

  def fetch(prompt, stopped:)
    sent = prompt.attachments
    return Fetched.new(prompt:, lines: []) if sent.empty?

    results = sent.first(MOST).map { |attachment| take(attachment, stopped) }
    Fetched.new(
      prompt: prompt.with(attachments: results.map(&:first)),
      lines: [(TOO_MANY if sent.size > MOST), *results.map(&:last)].compact.uniq
    )
  end

  def release = @conversations.release_media(@conversation)

  private

  def take(attachment, stopped)
    refusal = refusal_of(attachment)
    return [attachment.with(sha256: nil), refusal] if refusal

    media = @conversations.media
    kept = attachment.sha256
    return [attachment, nil] if kept && media.hold(@conversation, kept)

    missing = attachment.with(sha256: nil)
    return [missing, TOO_LARGE] if attachment.size > MAX_BYTES

    bytes = @fetch.call(attachment.reference, stopped)
    return [missing, TOO_LARGE] if bytes.bytesize > MAX_BYTES

    media_type = Lyre::PhotoType.of(bytes)
    return [missing, OTHER_TYPE] unless media_type

    [attachment.with(media_type:, sha256: media.keep(@conversation, bytes)), nil]
  rescue Lyre::Channel::AttachmentGone
    [attachment.with(sha256: nil), GONE]
  rescue Lyre::Channel::AttachmentTooLarge
    [attachment.with(sha256: nil), TOO_LARGE]
  end

  def refusal_of(attachment)
    return UNREAD unless attachment.kind == "photo"

    NO_IMAGES unless @images
  end
end
