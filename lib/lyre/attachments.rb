# frozen_string_literal: true

class Lyre::Attachments
  Fetched = Data.define(:prompt, :lines)

  MAX_BYTES = 20 * 1024 * 1024
  MOST = 10
  ONLY_TEXT = "I can only read text so far, no photos, voice messages or files."
  TOO_MANY = "I take only the first #{MOST} attachments of a message.".freeze
  TOO_LARGE = "An attachment is larger than 20 MB, so I didn't take it."
  GONE = "An attachment can't be downloaded any more. Please send it again."

  def initialize(conversation, conversations, &fetch)
    @conversation = conversation
    @conversations = conversations
    @fetch = fetch
  end

  def fetch(prompt, stopped:)
    sent = prompt.attachments
    return Fetched.new(prompt:, lines: []) if sent.empty?

    results = sent.first(MOST).map { |attachment| take(attachment, stopped) }
    Fetched.new(
      prompt: prompt.with(attachments: results.map(&:first)),
      lines: [ONLY_TEXT, (TOO_MANY if sent.size > MOST), *results.map(&:last)].compact.uniq
    )
  end

  def release = @conversations.release_media(@conversation)

  private

  def take(attachment, stopped)
    media = @conversations.media
    kept = attachment.sha256
    return [attachment, nil] if kept && media.hold(@conversation, kept)

    missing = attachment.with(sha256: nil)
    return [missing, TOO_LARGE] if attachment.size > MAX_BYTES

    bytes = @fetch.call(attachment.reference, stopped)
    return [missing, TOO_LARGE] if bytes.bytesize > MAX_BYTES

    [attachment.with(media_type: type_of(attachment, bytes), sha256: media.keep(@conversation, bytes)), nil]
  rescue Lyre::Channel::AttachmentGone
    [attachment.with(sha256: nil), GONE]
  rescue Lyre::Channel::AttachmentTooLarge
    [attachment.with(sha256: nil), TOO_LARGE]
  end

  def type_of(attachment, bytes)
    attachment.kind == "photo" ? Lyre::PhotoType.of(bytes) : attachment.media_type
  end
end
