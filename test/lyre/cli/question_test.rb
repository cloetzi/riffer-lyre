# frozen_string_literal: true

require "test_helper"
require "stringio"

describe Lyre::CLI::Question do
  describe ".yes?" do
    {nil => false, "\n" => false, "no\n" => false, "yesterday\n" => false, "y\n" => true, " YES \n" => true}.each do |
        answer,
        expected
      |
      it "asks and takes #{answer.inspect} as #{expected ? "yes" : "no"}" do
        out = StringIO.new
        agreed = Lyre::CLI::Question.yes?("Go on?", input: StringIO.new(answer.to_s), out:)

        assert_equal([expected, "Go on? [y/N] "], [agreed, out.string])
      end
    end
  end
end
