# frozen_string_literal: true

require "test_helper"

describe Lyre::Extensions::Skills do
  describe ".call" do
    it "names the extension skills" do
      assert_equal("skills", Lyre::Extensions::Skills.call(Lyre::Skills.new({})).name)
    end

    it "gives the agent the given skills" do
      skills = Lyre::Skills.new({})
      registrar = Lyre::Extensions::Skills.call(skills).trial({})

      assert_same(skills, registrar.skill_sources.fetch(0).call)
    end
  end
end
