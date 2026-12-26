# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"

describe Lyre::Review::SkillTool do
  let(:folder) { LearnedFolder.new }
  let(:draft) { Lyre::Review::Draft.new(folder.learned, "a") }

  after { folder.remove }

  def propose(name: "plan", description: "Plans", instructions: "Steps", auto: false)
    tool = Lyre::Review::SkillTool.build(draft, profile_skills: ["greet"], auto:).new
    tool.call_with_validation(context: nil, name:, description:, instructions:).content
  end

  def proposed = draft.edits.map { |edit| [edit.file, edit.before, edit.after] }

  ["", "Weekly plan", "../plan", "a" * 65].each do |name|
    it "refuses the name #{name.inspect}" do
      assert_equal([true, []], [propose(name:).start_with?("The name may have only"), proposed])
    end
  end

  {description: 200, instructions: 6000}.each do |field, limit|
    it "refuses an empty #{field}" do
      assert_equal(["The #{field} may not be empty.", []], [propose(field => " "), proposed])
    end

    it "refuses a #{field} over the limit and says how long it is" do
      assert_equal(
        ["The #{field} has #{limit + 1} characters, and may have #{limit}. Shorten it.", []],
        [propose(field => "a" * (limit + 1)), proposed]
      )
    end
  end

  it "refuses the name of a skill in the profile" do
    assert_equal(
      ["The owner wrote a skill with the name greet. It can't be changed here.", []],
      [propose(name: "greet"), proposed]
    )
  end

  it "refuses a second skill" do
    propose

    assert_equal(
      ["You proposed plan already, and a conversation can propose one skill.", 1],
      [propose(name: "tea"), proposed.size]
    )
  end

  it "shows a kept skill before it takes a new version" do
    folder.add(Lyre::State::Learned.skill("plan"), "Old steps")
    answers = Array.new(2) { propose(auto: true) }

    assert_equal(
      [true, "Proposed.", [["skills/plan/SKILL.md", "Old steps", Lyre::SkillText.render("plan", "Plans", "Steps")]]],
      [answers.first.end_with?("\n\nOld steps"), answers.last, proposed]
    )
  end

  it "takes the last version, as an offer" do
    propose
    propose(description: " Plans\na week ", instructions: " More steps ")

    assert_equal(
      [["offers/plan/SKILL.md", nil, Lyre::SkillText.render("plan", "Plans a week", "More steps")]],
      proposed
    )
  end
end
