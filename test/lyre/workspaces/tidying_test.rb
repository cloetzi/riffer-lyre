# frozen_string_literal: true

require "test_helper"

describe Lyre::Workspaces::Tidying do
  let(:stopped) { [] }
  let(:workspaces) do
    stopped = self.stopped()
    Object.new.tap do |fake|
      fake.define_singleton_method(:tidy) { |&block| stopped << block.call }
    end
  end

  let(:tidying) { Lyre::Workspaces::Tidying.new(workspaces) }

  it "tidies up until it is cancelled" do
    tidying.run
    tidying.cancel
    tidying.run

    assert_equal([false, true], stopped)
  end

  it "is always the same work, which comes again after it was given up" do
    tidying.give_up

    assert_equal(tidying.id, Lyre::Workspaces::Tidying.new(workspaces).id)
  end
end
