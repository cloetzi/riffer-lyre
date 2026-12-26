# frozen_string_literal: true

require "test_helper"
require "faraday"

describe Lyre::ModelFailure do
  describe ".message" do
    it "puts a failure on one line" do
      error = Riffer::Error.new("overloaded:\n  try later")

      assert_equal("overloaded: try later", Lyre::ModelFailure.message(error))
    end

    it "puts a connection failure on one line" do
      error = Faraday::ConnectionFailed.new("Connection refused - connect(2) for 127.0.0.1:9")

      assert_equal(
        "Connection refused - connect(2) for 127.0.0.1:9",
        Lyre::ModelFailure.message(error)
      )
    end
  end
end
