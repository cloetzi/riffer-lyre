# frozen_string_literal: true

require "test_helper"
require "support/environment"

describe Lyre::TimeZone do
  describe ".problems" do
    it "names each zone that the machine doesn't have" do
      assert_equal(
        [
          "time zone \"Mars/Olympus\" is not in /usr/share/zoneinfo on this machine; " \
            "check the name, or install the time zones (tzdata)"
        ],
        Lyre::TimeZone.problems(["Europe/Paris", "Mars/Olympus"])
      )
    end
  end

  describe ".use" do
    it "keeps the zone of the process without a name" do
      zone = Environment.with({"TZ" => "Asia/Tokyo"}) { Lyre::TimeZone.use(nil) { Time.at(0).hour } }

      assert_equal(9, zone)
    end

    it "uses the zone for the whole process until the block ends" do
      hours = Environment.with({"TZ" => "UTC"}) do
        [Lyre::TimeZone.use("Asia/Tokyo") { Time.at(0).hour }, Time.at(0).hour]
      end

      assert_equal([9, 0], hours)
    end
  end
end
