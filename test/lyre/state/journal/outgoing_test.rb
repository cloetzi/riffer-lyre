# frozen_string_literal: true

require "test_helper"

describe Lyre::State::Journal::Outgoing do
  let(:outgoing) { Lyre::State::Journal::Outgoing.new }

  before do
    [%w[a $1], %w[b $2], %w[c $1], %w[d $2]].each do |id, cause|
      outgoing.apply({type: "text", id:, cause:, room: "!home", text: "Hello", last: false})
    end
  end

  def waiting = outgoing.texts.map(&:id)

  describe "#apply" do
    it "keeps the texts in their order until each has arrived" do
      outgoing.apply({type: "arrived", id: "b"})

      assert_equal(%w[a c d], waiting)
    end

    it "drops the texts of a message that is done" do
      outgoing.apply({type: "done", id: "$1"})

      assert_equal(%w[b d], waiting)
    end

    it "ignores what is not about texts" do
      outgoing.apply({type: "position", position: "s1"})

      assert_equal(%w[a b c d], waiting)
    end
  end
end
