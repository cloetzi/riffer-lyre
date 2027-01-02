# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/conversation_folder"
require "support/owner_prompt"
require "support/running_sandbox"
require "support/speech_endpoint"

describe Lyre::Attachments do
  let(:folder) { ConversationFolder.new }
  let(:fetched) { [] }

  after { folder.remove }

  def photo(...) = Attachments.photo(...)

  def voice(reference) = Attachments.photo(reference, kind: "voice").with(media_type: "audio/ogg")

  def gif(text) = "GIF89a #{text}".b

  def digest(text) = Digest::SHA256.hexdigest(gif(text))

  def fetch(*sent, images: true, speech: nil, sandbox: nil, said: "Look", &answer)
    answer ||= -> (reference, _stopped) { gif(reference) }
    attachments = folder.attachments(images:, speech:, sandbox:) do |reference, stopped|
      fetched << reference
      answer.call(reference, stopped)
    end

    attachments.fetch(OwnerPrompt.build("Look", said:, attachments: sent), stopped: -> { false })
  end

  def names(result) = result.prompt.attachments.map(&:sha256)

  def files = Dir.children(File.join(folder.dir, "runtime/media"))

  describe "#fetch" do
    it "leaves a message without attachments alone" do
      assert_equal(
        Lyre::Attachments::Fetched.new(prompt: OwnerPrompt.build("Look", said: "Look"), lines: []),
        fetch
      )
    end

    it "fetches no files without a sandbox, and says so once" do
      result = fetch(photo("a", kind: "file"), photo("b", kind: "file", sha256: "old"))

      assert_equal(
        [[], [nil, nil], [Lyre::Attachments::NO_SANDBOX]],
        [fetched, names(result), result.lines]
      )
    end

    it "fetches no voice message without a model for speech, and says so" do
      result = fetch(voice("a"))

      assert_equal(
        [[], "Look", [voice("a")], [Lyre::Attachments::NO_SPEECH]],
        [fetched, result.prompt.said, result.prompt.attachments, result.lines]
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

  describe "#fetch with a voice message" do
    after { @endpoint&.stop }

    def hear(*sent, answer: SpeechEndpoint.text("Call Ann."), **, &)
      @endpoint = SpeechEndpoint.new(answer)
      speech = Lyre::Config::Speech.new(url: @endpoint.url, key: nil, model: "whisper", timeout: 5)
      fetch(*sent, speech:, **, &)
    end

    it "adds what was heard to the owner's words, says it, and keeps no audio" do
      result = hear(voice("a"), said: "")

      assert_equal(
        [["Look Call Ann.", "Call Ann.", ["heard"]], ["Heard: \"Call Ann.\""], []],
        [[result.prompt.text, result.prompt.said, result.prompt.attachments.map(&:kind)], result.lines, files]
      )
    end

    it "puts what was heard behind the caption" do
      assert_equal("Look\nCall Ann.\nCall Ann.", hear(voice("a"), voice("b")).prompt.said)
    end

    it "does not listen again to what it has heard" do
      heard = hear(voice("a")).prompt
      again = fetch(*heard.attachments)

      assert_equal([["a"], heard.attachments, []], [fetched, again.prompt.attachments, again.lines])
    end

    it "fails when nothing was heard" do
      assert_raises_with_message(
        Lyre::Hearing::Failed,
        "I couldn't turn the voice message into text: nothing was heard"
      ) { hear(voice("a"), answer: SpeechEndpoint.text(" ")) }
    end

    it "goes on without one that is gone" do
      result = hear(voice("a")) { raise Lyre::Channel::AttachmentGone }

      assert_equal([[voice("a")], [Lyre::Attachments::GONE]], [result.prompt.attachments, result.lines])
    end
  end

  describe "#fetch with a file" do
    let(:sandbox) { RunningSandbox.new }
    let(:client) { Lyre::Sandbox.new("127.0.0.1:#{sandbox.port}") }

    after { sandbox.close }

    def send_files(*sent, **, &) = fetch(*sent, sandbox: client, **, &)

    def received
      Dir[File.join(sandbox.workspaces, "*/received/*")].to_h { |path| [File.basename(path), File.binread(path)] }
    end

    it "goes on without one that is gone" do
      result = send_files(Attachments.file) { raise Lyre::Channel::AttachmentGone }

      assert_equal(
        ["Look", [nil], [Lyre::Attachments::GONE]],
        [result.prompt.text, names(result), result.lines]
      )
    end

    it "fails when the sandbox doesn't take it" do
      sandbox.stop_listening

      assert_raises_with_message(
        Lyre::Attachments::NotStored,
        "I couldn't put your file into the sandbox. The sandbox can't be reached, or is busy."
      ) { send_files(Attachments.file) }
    end

    it "puts it into the workspace, and tells only the model where it is" do
      result = send_files(Attachments.file("a.csv", reference: "a"))

      assert_equal(
        [
          "Look\n[It is in the workspace as \"received/a.csv\", 8 bytes.]",
          "Look",
          [Attachments.file("a.csv", reference: "a", sha256: digest("a"))],
          [],
          {"a.csv" => gif("a")}
        ],
        [result.prompt.text, result.prompt.said, result.prompt.attachments, result.lines, received]
      )
    end

    it "gives two files with one name two names" do
      send_files(*%w[a b].map { |reference| Attachments.file("a.csv", reference:) })

      assert_equal({"a.csv" => gif("a"), "a-2.csv" => gif("b")}, received)
    end

    it "names a file without a name" do
      send_files(Attachments.file(nil, reference: "a"))

      assert_equal(["file"], received.keys)
    end

    it "fetches nothing again that it still has, and says once where it is" do
      first = send_files(Attachments.file).prompt
      again = folder
        .attachments(sandbox: client)
        .fetch(first, stopped: -> { false })

      assert_equal([1, first], [fetched.size, again.prompt])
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
