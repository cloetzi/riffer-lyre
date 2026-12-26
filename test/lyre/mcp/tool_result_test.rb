# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::ToolResult do
  def respond(content, max_result: 100, **rest)
    result = {"content" => content, **rest.transform_keys(&:to_s)}
    Lyre::Mcp::ToolResult.to_response(result, max_result:)
  end

  def outcome(response) = [response.error?, response.content]

  def text(text) = {"type" => "text", "text" => text}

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

    it "keeps a text of exactly the limit" do
      assert_equal("abcde", respond([text("abcde")], max_result: 5).content)
    end

    it "cuts a longer text and says how much is missing" do
      response = respond([text("abcdefgh")], max_result: 5)

      assert_equal("abcde\n[Cut 3 of 8 characters]", response.content)
    end

    it "says what it left out" do
      image = {"type" => "image", "data" => "aGk=", "mimeType" => "image/png"}
      response = respond([text("a chart"), image, image, {"type" => "audio"}])

      assert_equal("a chart\n[Left out, because only text is supported: 2 image, 1 audio]", response.content)
    end

    it "does not repeat a type that MCP does not define" do
      response = respond([{"type" => "x" * 1_000_000}, {"type" => "resource_link"}, {}])

      assert_equal(
        "[Left out, because only text is supported: 2 unknown, 1 resource_link]",
        response.content
      )
    end

    it "says that it left out a structured result without a text" do
      response = respond([], structuredContent: {"sum" => 3})

      assert_equal("[Left out, because only text is supported: 1 structured content]", response.content)
    end

    it "does not mention a structured result that comes with a text" do
      assert_equal("{\"sum\":3}", respond([text("{\"sum\":3}")], structuredContent: {"sum" => 3}).content)
    end

    it "is an error when the tool failed" do
      assert_equal([true, "no such city"], outcome(respond([text("no such city")], isError: true)))
    end

    it "cuts a long error too" do
      assert_equal("abcde\n[Cut 1 of 6 characters]", respond([text("abcdef")], max_result: 5, isError: true).content)
    end
  end
end
