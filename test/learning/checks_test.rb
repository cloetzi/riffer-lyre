# frozen_string_literal: true

require "test_helper"
require "learning"

class FoundResult
  def initialize(text, schedules)
    @text = text
    @schedules = schedules
  end

  def text(_place) = @text

  def runs(count) = @schedules.map { |times| times.first(count) }
end

describe Learning::Checks do
  def failure(check, text: "", schedules: [])
    Learning::Checks.failure(check, FoundResult.new(text, schedules))
  end

  def nine(day) = Time.new(2027, 1, day, 9)

  describe ".failure" do
    it "gives the reminders when one comes outside of its range" do
      check = {"runs" => ["2027-01-15 09:00 to 2027-01-15 09:00"]}

      assert_equal("2027-01-08 09:00", failure(check, schedules: [[nine(8)]]))
    end

    it "gives the reminders when there are more than one" do
      check = {"runs" => ["2027-01-15 09:00 to 2027-01-15 09:00"]}

      assert_equal("2027-01-15 09:00; 2027-01-16 09:00", failure(check, schedules: [[nine(15)], [nine(16)]]))
    end

    it "says that there is no reminder when one is expected" do
      assert_equal("no reminder", failure({"runs" => ["2027-01-15 09:00 to 2027-01-15 09:00"]}))
    end

    it "gives the reminder when none is expected" do
      assert_equal("2027-01-15 09:00", failure({"runs" => []}, schedules: [[nine(15)]]))
    end

    it "gives nothing when each run is in its range" do
      check = {"runs" => ["2027-01-15 09:00 to 2027-01-16 09:00", "2027-01-17 09:00 to 2027-01-18 09:00"]}

      assert_nil(failure(check, schedules: [[nine(16), nine(18)]]))
    end

    it "gives nothing when no reminder is there and none is expected" do
      assert_nil(failure({"runs" => []}))
    end

    it "gives the text that lacks the words" do
      assert_equal("Mia lives in Bern", failure({"in" => "facts", "has" => "basel"}, text: "Mia lives in Bern"))
    end

    it "gives the text that has words it must not have" do
      assert_equal("Mia lives in Bern", failure({"in" => "facts", "lacks" => "bern"}, text: "Mia lives in Bern"))
    end

    it "gives the text that has the words in another order" do
      check = {"in" => "facts", "in_order" => %w[list save]}

      assert_equal("save\nlist", failure(check, text: "save\nlist"))
    end

    it "gives nothing when the text fits, whatever the case and the lines" do
      check = {"in" => "facts", "has" => "SAVE", "lacks" => "delete", "in_order" => %w[list save]}

      assert_nil(failure(check, text: "list\nsave"))
    end
  end
end
