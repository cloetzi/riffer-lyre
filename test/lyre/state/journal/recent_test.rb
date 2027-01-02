# frozen_string_literal: true

require "test_helper"

describe Lyre::State::Journal::Recent do
  let(:recent) { Lyre::State::Journal::Recent.new(kept: 2) }

  def show(id, text = id) = recent.apply(Lyre::State::Journal::Recent.line_of(id, "!home", text))

  describe "#piece_of" do
    it "knows no message of another room" do
      show("$1")

      assert_equal(
        ["$1", nil, nil],
        [["$1", "!home"], ["$1", "!work"], ["$2", "!home"]].map { |of|
          recent.piece_of(*of)
        }
      )
    end

    it "puts the start of a long text on one line" do
      show("$1", "One\n]two  #{"a" * 400}")

      assert_equal("One ]two #{"a" * 291}…", recent.piece_of("$1", "!home"))
    end
  end

  describe "#apply" do
    it "takes a message that came in" do
      recent.apply({type: "received", id: "$1", room: "!home", text: "", attachments: [{kind: "photo"}]})

      assert_equal("[photo]", recent.piece_of("$1", "!home"))
    end

    it "keeps the last messages, and one that comes again only once" do
      %w[$1 $2 $1 $3].each { |id| show(id) }

      assert_equal(%w[$1 $3], recent.lines.map { |line| line.fetch(:id) })
    end
  end
end
