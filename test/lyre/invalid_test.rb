# frozen_string_literal: true

require "test_helper"

describe Lyre::Invalid do
  it "holds the problems and puts each on its own line of the message" do
    error = Lyre::Invalid.new(["no model", "no key"])

    assert_equal([["no model", "no key"], "no model\nno key"], [error.problems, error.message])
  end
end
