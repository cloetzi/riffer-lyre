# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"

describe Lyre::Review::NoteTool do
  let(:folder) { LearnedFolder.new }
  let(:draft) { Lyre::Review::Draft.new(folder.learned, "a") }

  after { folder.remove }

  def write(text) = Lyre::Review::NoteTool.build(draft).new.call_with_validation(context: nil, text:).content

  it "refuses an empty note" do
    assert_equal(["The note is empty.", nil], [write(" "), draft.note])
  end

  it "refuses a note over the limit and says how long it is" do
    assert_equal(
      ["The note has 1501 characters, and may have 1500. Shorten it.", nil],
      [write("a" * 1501), draft.note]
    )
  end

  it "keeps the last note" do
    ["First", " #{"a" * 1500} "].each { |text| write(text) }

    assert_equal("a" * 1500, draft.note)
  end
end
