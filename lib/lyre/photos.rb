# frozen_string_literal: true

# riffer-rig's prompt takes only text, and a saved photo loses its bytes, so Lyre adds the photos to the
# messages itself: https://github.com/cloetzi/riffer-lyre/issues/210
class Lyre::Photos
  MOST_BYTES = 30 * 1024 * 1024
  NOT_SHOWN = "[%d of them could not be shown to you.]"

  def initialize(media, shown:)
    @media = media
    @shown = shown
  end

  def add(message, attachments)
    files = files_of(attachments.map(&:to_h), new_budget)
    files.empty? ? message : Riffer::Messages::User.new(message.content, id: message.id, files:)
  end

  def keep(conversation, files)
    files.map do |file|
      {kind: "photo", media_type: file.media_type, sha256: @media.keep(conversation, file.data_bytes.to_s)}
    end
  end

  def add_saved(messages)
    budget = new_budget
    messages
      .reverse
      .map { |saved| saved.key?(:attachments) ? with_files(saved, budget) : saved }
      .reverse
  end

  def limit(messages)
    budget = new_budget
    messages
      .reverse
      .map { |message| message.is_a?(Riffer::Messages::User) ? within(message, budget) : message }
      .reverse
  end

  private

  def new_budget = Lyre::Photos::Budget.new(MOST_BYTES)

  def with_files(saved, budget)
    attachments = saved.fetch(:attachments)
    files = files_of(attachments, budget)
    missing = attachments.size - files.size
    if missing.positive? &&
        saved[:source] == "tool"
      saved = {**saved, content: "#{saved.fetch(:content)}\n#{format(NOT_SHOWN, missing)}"}
    end

    files.empty? ? saved : {**saved, files:}
  end

  def within(message, budget)
    files = message.files.reverse.select { |file| budget.take?(file.data_bytes.to_s.bytesize) }.reverse
    return message if files.size == message.files.size

    Riffer::Messages::User.new(message.content, id: message.id, files:)
  end

  def files_of(attachments, budget)
    return [] unless @shown

    attachments.reverse.filter_map { |attachment| file_of(attachment, budget) }.reverse
  end

  def file_of(attachment, budget)
    name = attachment.fetch(:sha256)
    return if name.nil? || attachment.fetch(:kind) != "photo" || budget.spent?

    bytes = @media.read(name)
    type = Lyre::PhotoType.of(bytes) if bytes
    Riffer::Messages::User::FilePart.new(media_type: type, bytes:) if bytes && type && budget.take?(bytes.bytesize)
  end
end
