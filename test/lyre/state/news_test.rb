# frozen_string_literal: true

require "test_helper"

describe Lyre::State::News do
  let(:told) { [] }
  let(:news) { Lyre::State::News.new({one: review("A", "B")}) { |episode, _review| told << episode } }

  def review(*lines) = Lyre::State::Review.new(outcome: "done", lines:, recorded_at: "2026-01-02T03:04:05.000Z")

  describe "#add" do
    it "keeps the lines until they are told" do
      news.add(:two, review("C"))
      lines = []
      news.tell { |line| lines << line }

      assert_equal(%w[A B C], lines)
    end
  end

  describe "#replace" do
    it "forgets the lines of before" do
      news.replace({two: review("C")})
      news.tell { |line| told << line }

      assert_equal(["C", :two], told)
    end
  end

  describe "#tell" do
    it "keeps the lines when they could not be told" do
      begin
        news.tell { |_line| raise IOError }
      rescue IOError
        told << :failed
      end

      news.tell { |line| told << line }

      assert_equal([:failed, "A", "B", :one], told)
    end

    it "tells them once" do
      2.times { news.tell { |line| told << line } }

      assert_equal(["A", "B", :one], told)
    end
  end
end
