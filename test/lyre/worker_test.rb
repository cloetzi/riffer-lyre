# frozen_string_literal: true

require "test_helper"

describe Lyre::Worker do
  let(:told) { [] }

  def start(&) = Lyre::Worker.start(failed: told.method(:<<).to_proc, &).join

  describe ".start" do
    [IOError, NotImplementedError].each do |error|
      it "tells the class of #{error} and nothing of its message" do
        start { raise error, "a private text" }

        assert_equal([error.to_s], told)
      end
    end

    it "tells nothing when the work is done" do
      start { nil }

      assert_empty(told)
    end
  end
end
