# frozen_string_literal: true

require "test_helper"

describe Lyre::Channel do
  describe ".conversation_id" do
    it "is a file name that names the channel, whatever the room is called" do
      assert_match(/\Amatrix-\h{64}\z/, Lyre::Channel.conversation_id("matrix", "!../é:example.org#{"x" * 300}"))
    end

    it "is the same for the same room and differs for another room or channel" do
      ids = [%w[matrix !a], %w[matrix !a], %w[matrix !A], %w[signal !a]].map do |channel, room|
        Lyre::Channel.conversation_id(channel, room)
      end

      assert_equal([true, 3], [ids[0] == ids[1], ids.uniq.size])
    end
  end
end
