# frozen_string_literal: true

require "test_helper"

describe Lyre::Recall::Fold do
  describe ".call" do
    {"A Book" => "a book", "Élan VITAL" => "elan vital", "Straße" => "strasse"}.each do |text, folded|
      it "turns #{text.inspect} into #{folded.inspect}" do
        assert_equal(folded, Lyre::Recall::Fold.call(text))
      end
    end
  end
end
