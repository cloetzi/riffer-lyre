# frozen_string_literal: true

require "test_helper"

describe Lyre::Mcp::NoSignIns do
  it "has no sign-in and keeps none" do
    Lyre::Mcp::NoSignIns.change("calendar") { {"tokens" => {}} }

    assert_empty(Lyre::Mcp::NoSignIns.read("calendar"))
  end
end
