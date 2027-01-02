# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/offered_episode"

describe Lyre::Extensions::SendFile do
  let(:cancel_flag) { Riffer::Rig::Runtime::CancelFlag.new }
  let(:context) { Riffer::Agent::Context.new({cancel_flag:}) }
  let(:delivered) { [] }
  let(:found) { "a,b" }
  let(:asked) { [] }
  let(:sending) do
    read = lambda do |path, stopped|
      asked << path
      found unless stopped.call
    end

    Lyre::Extensions::Sending.new(read:, deliver: -> (*file) { delivered << file })
  end

  let(:tool) { Lyre::Extensions::SendFile.call(sending).trial({}).tools.fetch("send_file") }

  def send_file(**) = tool.new.call_with_validation(context:, **)

  describe ".load" do
    def build(chat)
      folder = LearnedFolder.new
      loaded, problems = Lyre::Extensions::SendFile.load(nil, {})
      [loaded.build(nil, OfferedEpisode.build(folder, chat:)).nil?, problems]
    ensure
      folder.remove
    end

    it "has the tool only in a chat that can send files" do
      chats = [nil, OfferedEpisode.chat, OfferedEpisode.chat(sending:)]

      assert_equal([[true, []], [true, []], [false, []]], chats.map { |chat| build(chat) })
    end
  end

  describe "the tool" do
    it "refuses a context from the model, which would replace the one that stops it" do
      call = Riffer::Messages::Assistant::ToolCall.new(
        call_id: "1",
        name: "send_file",
        arguments: JSON.generate(path: "a.csv", context: "x")
      )
      _call, response = Riffer::Tools::Runtime::Inline.new.execute([call], tools: [tool], context:).first

      assert_equal([Lyre::Mcp::Tool::CONTEXT_REFUSAL, []], [response.content, asked])
    end

    it "sends nothing in a turn that was stopped" do
      cancel_flag.set

      assert_equal([:cancelled, []], [send_file(path: "a.csv").error_type, delivered])
    end

    describe "without the file" do
      let(:found) { Lyre::Sandbox::Failed.new(reason: "There is no such file.") }

      it "says why" do
        response = send_file(path: "a.csv")

        assert_equal([true, "There is no such file.", []], [response.error?, response.content, delivered])
      end
    end

    it "sends the file with a safe name and the line of text" do
      response = send_file(path: "out/my hikes.csv", text: " Here ")
      send_file(path: "b.csv")

      assert_equal(
        [
          "The owner gets the file as \"my_hikes.csv\", 3 bytes.",
          [["a,b", "my_hikes.csv", "Here"], ["a,b", "b.csv", ""]],
          ["out/my hikes.csv", "b.csv"]
        ],
        [response.content, delivered, asked]
      )
    end
  end
end
