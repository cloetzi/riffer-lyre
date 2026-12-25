# frozen_string_literal: true

require "test_helper"

describe Lyre do
  it "loads every file" do
    assert_silent { Zeitwerk::Loader.eager_load_namespace(Lyre) }
  end
end
