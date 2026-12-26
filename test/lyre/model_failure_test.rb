# frozen_string_literal: true

require "test_helper"

describe Lyre::ModelFailure do
  describe ".message" do
    it "names the address that could not be reached" do
      error = OpenAI::Errors::APIConnectionError.new(url: URI("http://127.0.0.1:9/v1"))

      assert_equal("Connection error. url=http://127.0.0.1:9/v1", Lyre::ModelFailure.message(error))
    end

    it "puts any other failure on one line" do
      error = Riffer::Error.new("overloaded:\n  try later")

      assert_equal("overloaded: try later", Lyre::ModelFailure.message(error))
    end
  end
end
