# frozen_string_literal: true

require "test_helper"

describe Lyre::State::TextIds do
  it "gives each text the id that it was sent with, its message and its room" do
    received = [["$1", "!home"], ["$2", "!work"]].map { |id, room| {type: "received", id:, room:} }
    texts = [["$1", "One"], ["$2", "Two"], ["$1", "Three"]].map { |id, text| {type: "text", id:, text:, last: false} }
    done = {type: "done", id: "$2"}

    assert_equal(
      [
        *received,
        {type: "text", id: "$1-0", cause: "$1", room: "!home", text: "One", last: false},
        {type: "text", id: "$2-0", cause: "$2", room: "!work", text: "Two", last: false},
        {type: "text", id: "$1-1", cause: "$1", room: "!home", text: "Three", last: false},
        done
      ],
      Lyre::State::TextIds.add([*received, *texts, done])
    )
  end
end
