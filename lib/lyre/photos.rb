# frozen_string_literal: true

# riffer-rig's prompt takes only text, and a saved photo loses its bytes, so Lyre adds the photos to the
# messages itself: https://github.com/cloetzi/riffer-lyre/issues/210
class Lyre::Photos
  def initialize(media, shown:)
    @media = media
    @shown = shown
  end

  def add(message, attachments)
    files = files_of(attachments.map(&:to_h))
    files.empty? ? message : Riffer::Messages::User.new(message.content, id: message.id, files:)
  end

  def keep(conversation, files)
    files.map do |file|
      {kind: "photo", media_type: file.media_type, sha256: @media.keep(conversation, file.data_bytes.to_s)}
    end
  end

  def add_saved(saved)
    files = files_of(saved.fetch(:attachments, []))
    files.empty? ? saved : {**saved, files:}
  end

  private

  def files_of(attachments)
    return [] unless @shown

    attachments.filter_map do |attachment|
      name = attachment.fetch(:sha256)
      bytes = @media.read(name) if name && attachment.fetch(:kind) == "photo"
      type = Lyre::PhotoType.of(bytes) if bytes
      Riffer::Messages::User::FilePart.new(media_type: type, bytes:) if type
    end
  end
end
