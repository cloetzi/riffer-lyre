# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::Images do
  let(:images) { Lyre::Mcp::Images.new }

  def file(bytes) = Riffer::Messages::User::FilePart.new(media_type: "image/gif", bytes:)

  describe "#add" do
    it "takes no more than one message can carry" do
      added = Array.new(Lyre::Attachments::MOST + 1) { images.add("a__b", file("GIF89a")) }

      assert_equal([*[true] * Lyre::Attachments::MOST, false], added)
    end
  end

  describe "#take" do
    it "is nil when no image waits" do
      assert_nil(images.take)
    end

    it "gives the images in one message that names their tools, once" do
      %w[a__b c__d c__d].each_with_index { |tool, index| images.add(tool, file("GIF89a#{index}")) }
      message = images.take

      assert_equal(
        [
          "[Images that tools returned, in this order: a__b (1), c__d (2). The owner did not send them.]",
          %w[GIF89a0 GIF89a1 GIF89a2],
          nil
        ],
        [message.content, message.files.map(&:data_bytes), images.take]
      )
    end
  end

  describe "#clear" do
    it "drops what waits" do
      images.add("a__b", file("GIF89a"))
      images.clear

      assert_nil(images.take)
    end
  end
end
