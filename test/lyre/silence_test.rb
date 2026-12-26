# frozen_string_literal: true

require "test_helper"

describe Lyre::Silence do
  describe ".kept?" do
    ["NOTHING", " NOTHING.\n", "**NOTHING**", "Nothing."].each do |text|
      it "is true for #{text.inspect}" do
        assert(Lyre::Silence.kept?(text))
      end
    end

    ["NOTHING new today", "", "All done. NOTHING"].each do |text|
      it "is false for #{text.inspect}" do
        refute(Lyre::Silence.kept?(text))
      end
    end
  end
end
