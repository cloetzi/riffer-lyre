# frozen_string_literal: true

require "test_helper"

describe Lyre::SkillText do
  describe ".parse" do
    def parse(text)
      skill, instructions = Lyre::SkillText.parse("plan", text)
      skill && [skill.name, skill.description, skill.disable_model_invocation, skill.metadata, instructions]
    end

    ["Just text", "---\nname: plan\n---\n\nSteps", "---\nname: [\n---\n\nSteps"].each do |text|
      it "refuses #{text.inspect}" do
        assert_nil(parse(text))
      end
    end

    it "reads what was written, whatever the text has in it" do
      text = Lyre::SkillText.render("plan", "Plans: a \"week\" # now", "One\n---\nTwo")

      assert_equal(["plan", "Plans: a \"week\" # now", false, {}, "One\n---\nTwo"], parse(text))
    end

    it "takes the name of the folder and ignores every other field" do
      fields = "name: other\ndescription: Plans\nallowed-tools: all\nmodel: big\ndisable-model-invocation: true"

      assert_equal(["plan", "Plans", false, {}, "Steps"], parse("---\n#{fields}\n---\n\nSteps"))
    end
  end
end
