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

  describe "#add_saved" do
    it "leaves a saved message without photos alone" do
      assert_equal({role: "user", content: "Look"}, folder.photos.add_saved({role: "user", content: "Look"}))
    end

    it "gives a saved message its photos back" do
      attachments = [{kind: "photo", media_type: "image/gif", sha256: keep(gif)}]
      saved = folder.photos.add_saved({role: "user", content: "Look", attachments:})

      assert_equal([["image/gif", gif]], files(Riffer::Messages::User.from_hash(saved)))
    end
  end
end
