# frozen_string_literal: true

require "test_helper"
require "support/learned_folder"
require "support/saved_episode"

describe Lyre::Offers do
  let(:folder) { LearnedFolder.new }
  let(:sessions) { folder.sessions }
  let(:saved) { Lyre::State::Offers.new(sessions, [], clock: -> { Time.at(0) }) }
  let(:questions) { {"plan" => "Keep plan?", "tea" => "Keep tea?"} }
  let(:offers) { Lyre::Offers.new(saved, {"skill" => kind}) }

  before { SavedEpisode.start(sessions) }

  after { folder.remove }

  def kind
    known = questions
    Object.new.tap do |kind|
      kind.define_singleton_method(:question) { |name| known[name] }
      kind.define_singleton_method(:accept) { |offer| "Kept #{offer.name}." }
      kind.define_singleton_method(:decline) { |_offer| nil }
    end
  end

  def add(*names, kind: "skill") = names.each { |name| saved.add("a", kind, name) }

  def asked = [].tap { |lines| offers.make { |line| lines << line } }

  def names = [saved.waiting, saved.made].map { |found| found.map(&:name) }

  describe "#make" do
    it "leaves one of a kind that is turned off" do
      add("plan", kind: "other")

      assert_equal([[], [["plan"], []]], [asked, names])
    end

    it "drops one that has no question any more, and makes the next one" do
      add("gone", "plan", "tea")

      assert_equal([["Keep plan?"], [["tea"], ["plan"]]], [asked, names])
    end

    it "makes one again when it could not be asked" do
      add("plan")
      begin
        offers.make { |_line| raise IOError }
      rescue IOError
        failed = names
      end

      assert_equal([[["plan"], []], ["Keep plan?"], []], [failed, asked, asked])
    end
  end

  describe "#answer" do
    it "says nothing before an offer was made" do
      add("plan")

      assert_equal([nil, [["plan"], []]], [offers.answer("yes"), names])
    end

    ["yes", " Yes! ", "\u{1F44D} YES."].each do |words|
      it "accepts with #{words.inspect}, once" do
        add("plan")
        asked

        assert_equal(["Kept plan.", nil], Array.new(2) { offers.answer(words) })
      end
    end

    ["no", "yes, but later", "\u{1F44D}", "What's the weather?"].each do |words|
      it "takes #{words.inspect} for a no" do
        add("plan")
        asked

        assert_equal([nil, nil, [[], []]], [offers.answer(words), offers.answer("yes"), names])
      end
    end
  end
end
