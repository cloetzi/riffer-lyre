# frozen_string_literal: true

require "test_helper"

describe Lyre::SideTurn::LastText do
  let(:output) { Lyre::SideTurn::LastText.new }

  describe "#end_answer" do
    it "keeps only the text of the answer" do
      output.text("Let me look.")
      output.end_text
      output.notice("No tools.")
      [" Rain ", "at noon.\n"].each { |piece| output.text(piece) }
      output.end_answer

      assert_equal("Rain at noon.", output.answer)
    end
  end

  describe "#answer" do
    it "is nothing when the turn ended without one" do
      output.text("Let me")
      output.end_text

      assert_nil(output.answer)
    end
  end
end
