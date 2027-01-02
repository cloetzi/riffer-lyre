# frozen_string_literal: true

require "test_helper"
require "support/recorded_output"

describe Lyre::Conversation::NotedOutput do
  let(:output) { RecordedOutput.new }
  let(:noted) { [] }
  let(:noting) { Lyre::Conversation::NotedOutput.new(output) { |line| noted << line } }

  it "passes everything on and notes only the lines of Lyre" do
    noting.text("Let me look.")
    noting.end_text
    noting.notice("No tools.")
    noting.text("Noon.")
    noting.end_answer

    assert_equal(
      [[[:text, "Let me look."], [:notice, "No tools."], [:answer, "Noon."]], ["No tools."]],
      [output.rest, noted]
    )
  end

  it "tells when a line of Lyre has arrived" do
    arrived = []
    noting.notice("No tools.") { arrived << true }

    assert_equal([true], arrived)
  end
end
