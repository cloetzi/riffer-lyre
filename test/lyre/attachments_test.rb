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

  def voice(reference, **) = Attachments.photo(reference, kind: "voice", **)

  def fetch(*sent, &answer)
    answer ||= -> (reference, _stopped) { reference }
    attachments = folder.attachments do |reference, stopped|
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

    it "keeps what it fetched and names it in the prompt" do
      result = fetch(voice("a"))

      assert_equal(
        [[voice("a", sha256: Digest::SHA256.hexdigest("a"))], names(result), [Lyre::Attachments::ONLY_TEXT]],
        [result.prompt.attachments, files, result.lines]
      )
    end

    it "takes the type of a photo from its first bytes, whatever it says it is" do
      result = fetch(photo("a")) { "GIF89a".b }

      assert_equal("image/gif", result.prompt.attachments.first.media_type)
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
        [10, [Lyre::Attachments::ONLY_TEXT, Lyre::Attachments::TOO_MANY]],
        [result.prompt.attachments.size, result.lines]
      )
    end

    it "does not fetch one that says it is too large" do
      result = fetch(photo(size: Lyre::Attachments::MAX_BYTES + 1))

      assert_equal([[], [nil], Lyre::Attachments::TOO_LARGE], [fetched, names(result), result.lines.last])
    end

    it "counts the bytes, whatever size the attachment says it has" do
      largest = fetch(photo) { "a" * Lyre::Attachments::MAX_BYTES }
      larger = fetch(photo) { "a" * (Lyre::Attachments::MAX_BYTES + 1) }

      assert_equal(
        [files, [nil], Lyre::Attachments::TOO_LARGE],
        [names(largest), names(larger), larger.lines.last]
      )
    end

    it "goes on without one that is gone" do
      result = fetch(photo("a", sha256: "old"), photo("b")) do |reference, _stopped|
        reference == "a" ? raise(Lyre::Channel::AttachmentGone) : reference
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
