# frozen_string_literal: true

class Lyre::Attachments
  Fetched = Data.define(:prompt, :lines)
  Taken = Data.define(:attachment, :line, :heard, :place)

  MAX_BYTES = 20 * 1024 * 1024
  MOST = 10
  NO_SANDBOX = "I can't take files, because no sandbox is set up."
  NO_IMAGES = "My model can't look at photos, so it gets only your words."
  NO_SPEECH = "Voice messages are not set up, so I can't listen to yours."
  OTHER_TYPE = "I can only look at photos that are JPEG, PNG, GIF or WebP."
  TOO_MANY = "I take only the first #{MOST} attachments of a message.".freeze
  TOO_LARGE = "An attachment is larger than 20 MB, so I didn't take it."
  GONE = "An attachment can't be downloaded any more. Please send it again."
  HEARD = "Heard: \"%s\""
  STORED = "[It is in the workspace as \"%s\", %d bytes.]"
  NOT_STORED = "I couldn't put your file into the sandbox. %s"

  class NotStored < StandardError
  end

  def initialize(conversation, conversations, images:, speech:, files:, sandbox:, &fetch)
    @conversation = conversation
    @conversations = conversations
    @images = images
    @speech = speech
    @files = files
    @sandbox = sandbox
    @fetch = fetch
  end

  def fetch(prompt, stopped:)
    sent = prompt.attachments
    return Fetched.new(prompt:, lines: []) if sent.empty?

    taken = sent.first(MOST).map { |attachment| take(attachment, stopped) }
    words = with_heard(prompt, taken.filter_map(&:heard))
    Fetched.new(
      prompt: with_places(words, taken.filter_map(&:place)).with(attachments: taken.map(&:attachment)),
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

  def with_places(prompt, places)
    prompt.with(text: [prompt.text, *places.reject { |place| prompt.text.include?(place) }].join("\n"))
  end

  def take(attachment, stopped)
    case attachment.kind
    when "photo"
      @images ? take_photo(attachment, stopped) : refused(attachment, NO_IMAGES)
    when "voice"
      speech = @speech
      speech ? hear(attachment, speech, stopped) : refused(attachment, NO_SPEECH)
    when "heard"
      taken(attachment)
    else
      sandbox = @sandbox
      sandbox ? take_file(attachment, sandbox, stopped) : refused(attachment, NO_SANDBOX)
    end
  end

  def take_photo(attachment, stopped)
    media = @conversations.media
    kept = attachment.sha256
    return taken(attachment) if kept && media.hold(@conversation, kept)

    bytes, refusal = download(attachment, stopped)
    return refused(attachment, refusal) unless bytes

    media_type = Lyre::PhotoType.of(bytes)
    return refused(attachment, OTHER_TYPE) unless media_type

    sha256 = media.keep(@conversation, bytes)
    taken(attachment.with(media_type:, sha256:))
  end

  def take_file(attachment, sandbox, stopped)
    bytes, refusal = held(attachment) || download(attachment, stopped)
    return refused(attachment, refusal) unless bytes

    sha256 = @conversations.media.keep(@conversation, bytes)
    filename = @files.name(attachment.filename || Lyre::FileName::UNNAMED, sha256)
    path = Lyre::SentFiles.path(filename)
    problem = sandbox.store(Lyre::Sandbox.workspace(@conversation), path, bytes, @files, &stopped)
    raise NotStored, format(NOT_STORED, problem) if problem

    taken(attachment.with(filename:, sha256:), place: format(STORED, path, bytes.bytesize))
  end

  def held(attachment)
    kept = attachment.sha256
    bytes = @conversations.media.read(kept) if kept
    [bytes, nil] if bytes
  end

  def hear(attachment, speech, stopped)
    audio, refusal = download(attachment, stopped)
    return refused(attachment, refusal) unless audio

    heard = Lyre::Hearing.call(speech, audio, media_type: attachment.media_type, stopped:)
    Taken.new(attachment: attachment.with(kind: "heard"), line: format(HEARD, heard), heard:, place: nil)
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

  def taken(attachment, line: nil, place: nil) = Taken.new(attachment:, line:, heard: nil, place:)

  def refused(attachment, line)
    taken(attachment.with(sha256: nil), line:)
  end
end
