# frozen_string_literal: true

require "test_helper"

describe Lyre::Backup::Keys do
  it "derives both parts from the secret and the salt" do
    pairs = [%w[a s], %w[a s], %w[b s], %w[a t]].map do |secret, salt|
      keys = Lyre::Backup::Keys.new(secret, salt:)
      [keys.encryption, keys.check]
    end

    assert_equal([3, 3], [pairs.map(&:first).uniq.size, pairs.map(&:last).uniq.size])
  end
end
