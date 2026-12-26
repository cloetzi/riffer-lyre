# frozen_string_literal: true

require "test_helper"

describe Lyre::Printable do
  describe ".of" do
    it "takes out what a terminal could act on or what turns text around" do
      assert_equal("[31mred\nblue�", Lyre::Printable.of("\e[31mr\u009Bed\r\n\u202Eblue\xFF"))
    end

    it "keeps letters of any script and joined emoji" do
      assert_equal("né 👩‍🌾", Lyre::Printable.of("né 👩‍🌾"))
    end
  end
end
