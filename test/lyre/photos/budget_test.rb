# frozen_string_literal: true

require "test_helper"

describe Lyre::Photos::Budget do
  let(:budget) { Lyre::Photos::Budget.new(10) }

  it "takes what fits, up to the last byte" do
    assert_equal([true, true, true], [budget.take?(4), budget.take?(6), budget.spent?])
  end

  it "takes nothing more after something that did not fit, however small" do
    assert_equal([true, false, false, true], [budget.take?(4), budget.take?(7), budget.take?(1), budget.spent?])
  end
end
