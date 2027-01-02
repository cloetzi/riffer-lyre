# frozen_string_literal: true

require "test_helper"

describe Lyre::PhotoType do
  describe ".of" do
    it "knows the four types that models take by their first bytes" do
      starts = ["\xFF\xD8\xFF\xE0rest", "\x89PNG\r\n\x1A\nrest", "GIF89arest", "RIFF\n\xFF\x00\x00WEBPrest"]

      assert_equal(
        %w[image/jpeg image/png image/gif image/webp],
        starts.map { |bytes| Lyre::PhotoType.of(bytes) }
      )
    end

    it "calls everything else bytes" do
      assert_equal(
        ["application/octet-stream"] * 3,
        ["", "<svg/>", "not GIF89a"].map { |bytes| Lyre::PhotoType.of(bytes) }
      )
    end
  end
end
