# frozen_string_literal: true

class Lyre::Attachments
  Fetched = Data.define(:prompt, :lines)
  Taken = Data.define(:attachment, :line, :heard)

  MAX_BYTES = 20 * 1024 * 1024
  MOST = 10
  UNREAD = "I can't read files yet."
  NO_IMAGES = "My model can't look at photos, so it gets only your words."
  NO_SPEECH = "Voice messages are not set up, so I can't listen to yours."
  OTHER_TYPE = "I can only look at photos that are JPEG, PNG, GIF or WebP."
  TOO_MANY = "I take only the first #{MOST} attachments of a message.".freeze
  TOO_LARGE = "An attachment is larger than 20 MB, so I didn't take it."
  GONE = "An attachment can't be downloaded any more. Please send it again."
  HEARD = "Heard: \"%s\""

  def initialize(conversation, conversations, images:, speech:, &fetch)
    @conversation = conversation
    @conversations = conversations
    @images = images
    @speech = speech
    @fetch = fetch
  end

  def fetch(prompt, stopped:)
    sent = prompt.attachments
    return Fetched.new(prompt:, lines: []) if sent.empty?

    taken = sent.first(MOST).map { |attachment| take(attachment, stopped) }
    Fetched.new(
      prompt: with_heard(prompt, taken.filter_map(&:heard)).with(attachments: taken.map(&:attachment)),
      lines: [(TOO_MANY if sent.size > MOST), *taken.map(&:line)].compact.uniq
    )
  end

  def release = @conversations.release_media(@conversation)

  private

  def with_heard(prompt, heard)
    return prompt if heard.empty?

    said = [prompt.said.to_s, *heard].reject(&:empty?).join("\n")
    prompt.with(text: [prompt.text, *heard].join(" "), said:)
  end

  def take(attachment, stopped)
    case attachment.kind
    when "photo"
      @images ? take_photo(attachment, stopped) : refused(attachment, NO_IMAGES)
    when "voice"
      speech = @speech
      speech ? hear(attachment, speech, stopped) : refused(attachment, NO_SPEECH)
    when "heard"
      Taken.new(attachment:, line: nil, heard: nil)
    else
      refused(attachment, UNREAD)
    end
  end

  def take_photo(attachment, stopped)
    media = @conversations.media
    kept = attachment.sha256
    return Taken.new(attachment:, line: nil, heard: nil) if kept && media.hold(@conversation, kept)

    bytes, refusal = download(attachment, stopped)
    return refused(attachment, refusal) unless bytes

    media_type = Lyre::PhotoType.of(bytes)
    return refused(attachment, OTHER_TYPE) unless media_type

    sha256 = media.keep(@conversation, bytes)
    Taken.new(attachment: attachment.with(media_type:, sha256:), line: nil, heard: nil)
  end

  def hear(attachment, speech, stopped)
    audio, refusal = download(attachment, stopped)
    return refused(attachment, refusal) unless audio

    heard = Lyre::Hearing.call(speech, audio, media_type: attachment.media_type, stopped:)
    Taken.new(attachment: attachment.with(kind: "heard"), line: format(HEARD, heard), heard:)
  end

  def download(attachment, stopped)
    return [nil, TOO_LARGE] if attachment.size > MAX_BYTES

    bytes = @fetch.call(attachment.reference, stopped)
    bytes.bytesize > MAX_BYTES ? [nil, TOO_LARGE] : [bytes, nil]
  rescue Lyre::Channel::AttachmentTooLarge
    [nil, TOO_LARGE]
  rescue Lyre::Channel::AttachmentGone
    [nil, GONE]
  end

  def refused(attachment, line)
    Taken.new(attachment: attachment.with(sha256: nil), line:, heard: nil)
  end
end
