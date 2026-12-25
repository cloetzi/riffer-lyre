# frozen_string_literal: true

require "test_helper"
require "stringio"

describe Lyre::CLI do
  let(:fixtures) { File.expand_path("../fixtures/config", __dir__) }
  let(:usage) { "Usage: lyre check PROFILE_DIR\n" }

  def fixture(name)
    File.join(fixtures, name, "example")
  end

  def start(*arguments, env: {})
    out = StringIO.new
    err = StringIO.new
    status = Lyre::CLI.start(arguments, out:, err:, env:)
    [status, out.string, err.string]
  end

  describe ".start" do
    it "prints usage and returns 2 without arguments" do
      assert_equal([2, "", "lyre: no command given\n#{usage}"], start)
    end

    it "prints usage and returns 2 for an unknown command" do
      assert_equal([2, "", "lyre: unknown command \"chekc\"\n#{usage}"], start("chekc", fixture("valid")))
    end

    it "prints usage and returns 2 when check gets no folder" do
      assert_equal([2, "", "lyre: check takes one profile folder\n#{usage}"], start("check"))
    end

    it "prints usage and returns 2 when check gets more than one folder" do
      assert_equal(
        [2, "", "lyre: check takes one profile folder\n#{usage}"],
        start("check", fixture("valid"), fixture("no_shared"))
      )
    end

    it "prints usage and returns 2 when the folder does not exist" do
      assert_equal([2, "", "lyre: no such folder: \"no/such/profile\"\n#{usage}"], start("check", "no/such/profile"))
    end

    it "prints each problem on its own line and returns 1" do
      assert_equal(
        [
          1,
          "",
          <<~PROBLEMS
            example/.riffer/settings.json: "reasoning" must be one of "off", "low", "medium", "high", "xhigh", "max"
            example/.riffer/settings.json: unknown key "mcp.servers.calendar.timout"
          PROBLEMS
        ],
        start("check", fixture("schema_problem"))
      )
    end

    it "notes each unset variable and returns 0" do
      profile = fixture("missing_variables")

      assert_equal(
        [
          0,
          <<~OUTPUT,
            note: environment variable CALENDAR_KEY is not set
            note: environment variable ORG_ID is not set
            #{profile} is valid
          OUTPUT
                  ""
        ],
        start("check", profile)
      )
    end

    it "prints only that the profile is valid when its variables are set" do
      profile = fixture("valid")

      assert_equal([0, "#{profile} is valid\n", ""], start("check", profile, env: {"CALENDAR_KEY" => "hunter2"}))
    end
  end
end
