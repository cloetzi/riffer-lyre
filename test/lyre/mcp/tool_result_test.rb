# frozen_string_literal: true

require "test_helper"
require "base64"

describe Lyre::Mcp::ToolResult do
  def respond(content, max_result: 100, **rest)
    result = {"content" => content, **rest.transform_keys(&:to_s)}
    Lyre::Mcp::ToolResult.to_response(result, max_result:)
  end

  def image(bytes) = {"type" => "image", "data" => Base64.strict_encode64(bytes), "mimeType" => "image/png"}

  def keeping(content, room: 10)
    kept = []
    keep = -> (file) { (kept.size < room).tap { |fits| kept << file if fits } }
    response = Lyre::Mcp::ToolResult.to_response({"content" => content}, max_result: 100, keep:)
    [response.content, kept.map { |file| [file.media_type, file.data_bytes] }]
  end

  def outcome(response) = [response.error?, response.content]

  def text(text) = {"type" => "text", "text" => text}

  def cut(shown, length)
    "[Cut: these are the first #{shown} of #{length} characters. " \
      "To see the rest, ask for less or for a later part, if the tool allows it.]"
  end

  describe ".to_response" do
    it "is an error when the answer has no content" do
      assert_equal([true, "The server's answer has no content."], outcome(respond(nil)))
    end

    it "joins the texts" do
      assert_equal([false, "one\ntwo"], outcome(respond([text("one"), text("two")])))
    end

    it "skips content that is not an object" do
      assert_equal("one", respond(["text", text("one")]).content)
    end

    [false, true].each do |failed|
      it "replaces invalid UTF-8 in a text when isError is #{failed}" do
        assert_equal([failed, "x\uFFFDy"], outcome(respond([text("x\xFFy")], isError: failed)))
      end
    end

    it "keeps a text of exactly the limit" do
      assert_equal("abcde", respond([text("abcde")], max_result: 5).content)
    end

    it "cuts a longer text and says how to get the rest" do
      response = respond([text("abcdefgh")], max_result: 5)

      assert_equal("abcde\n#{cut(5, 8)}", response.content)
    end

    it "says what it left out" do
      image = {"type" => "image", "data" => "aGk=", "mimeType" => "image/png"}
      response = respond([text("a chart"), image, image, {"type" => "audio"}])

      assert_equal("a chart\n[Left out, because only text is supported: 2 image, 1 audio]", response.content)
    end

    it "keeps an image and says that it follows, whatever type the server claims" do
      gif = "GIF89a".b

      assert_equal(
        ["a chart\n[1 image from this call, in the next message.]", [["image/gif", gif]]],
        keeping([text("a chart"), image(gif)])
      )
    end

    it "says that the images follow when the answer has nothing else" do
      assert_equal("[2 images from this call, in the next message.]", keeping([image("GIF89a")] * 2).first)
    end

    [nil, "not base64!", Base64.strict_encode64("<svg/>")].each do |data|
      it "leaves out an image with the data #{data.inspect}" do
        content = [{"type" => "image", "data" => data}]

        assert_equal(
          ["[Left out: 1 image that is broken or not JPEG, PNG, GIF or WebP]", []],
          keeping(content)
        )
      end
    end

    it "leaves out an image that is too large" do
      large = "GIF89a".b + ("0".b * Lyre::Attachments::MAX_BYTES)

      assert_equal(["[Left out: 1 image larger than 20 MB]", []], keeping([image(large)]))
    end

    it "leaves out what the next message can't carry" do
      answer, kept = keeping([image("GIF89a")] * 2, room: 1)

      assert_equal(
        [
          "[1 image from this call, in the next message.]\n" \
            "[Left out: 1 image more than the 10 that the next message can carry]",
          1
        ],
        [answer, kept.size]
      )
    end

    it "keeps images and still says what else it left out" do
      assert_equal(
        "[Left out, because only text is supported: 1 audio]\n[1 image from this call, in the next message.]",
        keeping([{"type" => "audio"}, image("GIF89a")]).first
      )
    end

    it "does not repeat a type that MCP does not define" do
      response = respond([{"type" => "x" * 1_000_000}, {"type" => "resource_link"}, {}])

      assert_equal(
        "[Left out, because only text is supported: 2 unknown, 1 resource_link]",
        response.content
      )
    end

    it "gives a structured result as JSON when the answer has no content" do
      response = Lyre::Mcp::ToolResult.to_response({"structuredContent" => {"sum" => 3}}, max_result: 100)

      assert_equal([false, "{\"sum\":3}"], outcome(response))
    end

    [[], [{"type" => "text", "text" => ""}]].each do |content|
      it "gives a structured result as JSON when the content is #{content}" do
        assert_equal("{\"sum\":3}", respond(content, structuredContent: {"sum" => 3}).content)
      end
    end

    it "gives a structured result and says what it left out beside it" do
      response = respond([{"type" => "image"}], structuredContent: {"sum" => 3})

      assert_equal("{\"sum\":3}\n[Left out, because only text is supported: 1 image]", response.content)
    end

    it "cuts a long structured result" do
      response = respond([], max_result: 5, structuredContent: {"sum" => 3})

      assert_equal("{\"sum\n#{cut(5, 9)}", response.content)
    end

    it "says that it left out a structured result that is not an object" do
      response = respond([], structuredContent: [3])

      assert_equal("[Left out, because only text is supported: 1 structured content]", response.content)
    end

    it "does not mention a structured result that comes with a text" do
      assert_equal("{\"sum\":3}", respond([text("{\"sum\":3}")], structuredContent: {"sum" => 3}).content)
    end

    it "is an error when the tool failed" do
      assert_equal([true, "no such city"], outcome(respond([text("no such city")], isError: true)))
    end

    it "is an error with the structured result when the tool failed without a text" do
      response = respond([], structuredContent: {"code" => 404}, isError: true)

      assert_equal([true, "{\"code\":404}"], outcome(response))
    end

    it "cuts a long error too" do
      assert_equal("abcde\n#{cut(5, 6)}", respond([text("abcdef")], max_result: 5, isError: true).content)
    end

    it "is an error when a structured result can't be written as JSON" do
      response = respond([], structuredContent: {"name" => "x\xFF"})

      assert_equal([true, "The server's structured answer can't be written as JSON."], outcome(response))
    end
  end

  describe ".cut?" do
    it "knows an answer that was cut from one that wasn't" do
      answers = [2, 3].map { |max_result| respond([text("abc")], max_result:).content }

      assert_equal([true, false], answers.map { |answer| Lyre::Mcp::ToolResult.cut?(answer) })
    end
  end
end
