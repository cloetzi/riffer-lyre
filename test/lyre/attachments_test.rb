# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/conversation_folder"
require "support/owner_prompt"

describe Lyre::Attachments do
  let(:folder) { ConversationFolder.new }
  let(:fetched) { [] }

  after { folder.remove }

  def photo(...) = Attachments.photo(...)

  def gif(text) = "GIF89a #{text}".b

  def digest(text) = Digest::SHA256.hexdigest(gif(text))

  def fetch(*sent, images: true, &answer)
    answer ||= -> (reference, _stopped) { gif(reference) }
    attachments = folder.attachments(images:) do |reference, stopped|
      fetched << reference
      answer.call(reference, stopped)
    end

    attachments.fetch(OwnerPrompt.build("Look", attachments: sent), stopped: -> { false })
  end

  def names(result) = result.prompt.attachments.map(&:sha256)

  def files = Dir.children(File.join(folder.dir, "runtime/media"))

  describe "#fetch" do
    it "leaves a message without attachments alone" do
      assert_equal(
        Lyre::Attachments::Fetched.new(prompt: OwnerPrompt.build("Look"), lines: []),
        fetch
      )
    end

    it "fetches neither voice messages nor files, and says once that it can't read them" do
      result = fetch(photo("a", kind: "voice"), photo("b", kind: "file", sha256: "old"))

      assert_equal(
        [[], [nil, nil], [Lyre::Attachments::UNREAD]],
        [fetched, names(result), result.lines]
      )
    end

    it "fetches no photo for a model that can't look at it, and says so" do
      result = fetch(photo("a"), images: false)

      assert_equal([[], [nil], [Lyre::Attachments::NO_IMAGES]], [fetched, names(result), result.lines])
    end

    it "keeps what it fetched and names it in the prompt" do
      result = fetch(photo("a"))

      assert_equal(
        [[photo("a", sha256: digest("a")).with(media_type: "image/gif")], names(result), []],
        [result.prompt.attachments, files, result.lines]
      )
    end

    it "fetches nothing again that it still has" do
      again = fetch(*fetch(photo("a")).prompt.attachments)

      assert_equal([["a"], files], [fetched, names(again)])
    end

    it "fetches again what was deleted meanwhile" do
      fetch(photo("a", sha256: "gone"))

      assert_equal([["a"], 1], [fetched, files.size])
    end

    it "takes 10 attachments of a message and says so" do
      result = fetch(*Array.new(11) { |number| photo(number.to_s) })

      assert_equal(
        [10, [Lyre::Attachments::TOO_MANY]],
        [result.prompt.attachments.size, result.lines]
      )
    end

    it "does not fetch one that says it is too large" do
      result = fetch(photo(size: Lyre::Attachments::MAX_BYTES + 1))

      assert_equal([[], [nil], Lyre::Attachments::TOO_LARGE], [fetched, names(result), result.lines.last])
    end

    it "counts the bytes, whatever size the attachment says it has" do
      largest = fetch(photo) { gif("").ljust(Lyre::Attachments::MAX_BYTES) }
      larger = fetch(photo) { gif("").ljust(Lyre::Attachments::MAX_BYTES + 1) }

      assert_equal(
        [files, [nil], Lyre::Attachments::TOO_LARGE],
        [names(largest), names(larger), larger.lines.last]
      )
    end

    it "does not keep a photo whose bytes are of another type, whatever it says it is" do
      result = fetch(photo) { "<svg/>".b }

      assert_equal([[nil], [], [Lyre::Attachments::OTHER_TYPE]], [names(result), files, result.lines])
    end

    it "goes on without one that is gone" do
      result = fetch(photo("a", sha256: "old"), photo("b")) do |reference, _stopped|
        reference == "a" ? raise(Lyre::Channel::AttachmentGone) : gif(reference)
      end

      assert_equal([nil, *files, Lyre::Attachments::GONE], [*names(result), result.lines.last])
    end

    it "goes on without one that the channel stopped reading because of its size" do
      result = fetch(photo) { raise Lyre::Channel::AttachmentTooLarge }

      assert_equal([[nil], Lyre::Attachments::TOO_LARGE], [names(result), result.lines.last])
    end
  end

  describe "#release" do
    it "deletes what no message named" do
      fetch(photo("a"))
      folder.attachments.release

      assert_empty(files)
    end
  end
end
