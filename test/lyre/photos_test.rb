# frozen_string_literal: true

require "test_helper"
require "digest"
require "support/attachments"
require "support/conversation_folder"

describe Lyre::Photos do
  let(:folder) { ConversationFolder.new }
  let(:gif) { "GIF89a".b }

  after { folder.remove }

  def keep(bytes) = folder.media.keep("room", bytes)

  def photo(**) = Attachments.photo(**)

  def asked = Riffer::Messages::User.new("Look", id: "1")

  def files(message) = message.files.map { |file| [file.media_type, file.data_bytes] }

  describe "#add" do
    it "leaves a message alone whose attachments are no photos that are there" do
      voice = photo(kind: "voice", sha256: keep(gif))
      message = asked

      assert_same(message, folder.photos.add(message, [voice, photo(sha256: "gone"), photo]))
    end

    it "shows a model without eyes nothing" do
      assert_empty(folder.photos(shown: false).add(asked, [photo(sha256: keep(gif))]).files)
    end

    it "leaves out a photo that no model takes" do
      assert_empty(folder.photos.add(asked, [photo(sha256: keep("<svg/>"))]).files)
    end

    it "gives the message its photos" do
      shown = folder.photos.add(asked, [photo(sha256: keep(gif))])

      assert_equal(["Look", "1", [["image/gif", gif]]], [shown.content, shown.id, files(shown)])
    end
  end

  describe "#keep" do
    it "keeps the bytes and gives what a saved message says about them" do
      files = [Riffer::Messages::User::FilePart.new(media_type: "image/gif", bytes: gif)]
      kept = folder.photos.keep("room", files)

      assert_equal(
        [[{kind: "photo", media_type: "image/gif", sha256: Digest::SHA256.hexdigest(gif)}], gif],
        [kept, folder.media.read(kept.first.fetch(:sha256))]
      )
    end
  end

  def kept_photo(size, name)
    {kind: "photo", media_type: "image/gif", sha256: keep("GIF89a#{name}".b.ljust(size, "."))}
  end

  def names(files) = files.to_a.map { |file| file.data_bytes[6] }

  let(:most) { Lyre::Photos::MOST_BYTES }

  describe "#add_saved" do
    it "leaves a saved message without photos alone" do
      saved = [{role: "user", content: "Look"}]

      assert_equal(saved, folder.photos.add_saved(saved))
    end

    it "says in a message with a tool's images how many are not there, and not in one of the owner" do
      attachments = [{kind: "photo", media_type: "image/gif", sha256: nil}]
      saved = %w[tool owner].map { |source| {role: "user", content: "Images", source:, attachments:} }

      assert_equal(
        ["Images\n#{format(Lyre::Photos::NOT_SHOWN, 1)}", "Images"],
        folder.photos.add_saved(saved).map { |message| message.fetch(:content) }
      )
    end

    it "gives back only the newest photos that fit into one request together" do
      saved = [%w[a b], %w[c d]].map do |group|
        {role: "user", content: "Look", attachments: group.map { |name| kept_photo(most / 3, name) }}
      end

      assert_equal([%w[b], %w[c d]], folder.photos.add_saved(saved).map { |message| names(message[:files]) })
    end

    it "gives a saved message its photos back" do
      attachments = [{kind: "photo", media_type: "image/gif", sha256: keep(gif)}]
      saved = folder.photos.add_saved([{role: "user", content: "Look", attachments:}])

      assert_equal([["image/gif", gif]], files(Riffer::Messages::User.from_hash(saved.first)))
    end
  end

  describe "#limit" do
    def with_photos(*sizes)
      files = sizes.map.with_index do |size, index|
        Riffer::Messages::User::FilePart.new(media_type: "image/gif", bytes: "GIF89a#{index}".b.ljust(size, "."))
      end

      Riffer::Messages::User.new("Look [photo]", id: "1", files:)
    end

    it "leaves messages alone whose photos fit together" do
      messages = [with_photos(most / 2), Riffer::Messages::Assistant.new("Nice."), with_photos(most / 2)]

      assert_equal(messages, folder.photos.limit(messages))
    end

    it "leaves out the oldest photos, and every one before the first that does not fit" do
      limited = folder.photos.limit([with_photos(10), with_photos(most / 2, most / 2), with_photos(most / 2)])

      assert_equal(
        [[[], %w[1], %w[0]], ["Look [photo]"] * 3, %w[1 1 1]],
        [limited.map { |shown| names(shown.files) }, limited.map(&:content), limited.map(&:id)]
      )
    end
  end
end
