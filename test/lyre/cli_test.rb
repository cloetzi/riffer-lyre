# frozen_string_literal: true

require "test_helper"
require "support/matrix_settings"
require "stringio"
require "support/profile_folder"

describe Lyre::CLI do
  let(:fixtures) { File.expand_path("../fixtures/config", __dir__) }
  let(:usage) {
    "Usage: lyre check PROFILE_DIR\n       lyre config PROFILE_DIR\n       lyre ask [--dev] PROFILE_DIR QUESTION\n" \
      "       lyre chat [--dev] --state DIR PROFILE_DIR\n" \
      "       lyre login --state DIR PROFILE_DIR\n" \
      "       lyre serve [--dev] --state DIR PROFILE_DIR\n" \
      "       lyre backup --state DIR PROFILE_DIR > FILE\n" \
      "       lyre restore --state DIR PROFILE_DIR < FILE\n" \
      "       lyre learned --state DIR [log | undo ID]\n" \
      "       lyre mcp login [SERVER] --state DIR PROFILE_DIR\n" \
      "       lyre mcp logout SERVER --state DIR PROFILE_DIR\n"
  }

  let(:folders) { [] }

  after { folders.each(&:remove) }

  def fixture(name)
    File.join(fixtures, name, "example")
  end

  def mock_profile(settings = {})
    folder = ProfileFolder.new
    folders << folder
    folder.write_settings("model" => "mock/model", **settings)
    folder.path
  end

  def start(*arguments, env: {}, input: StringIO.new)
    out = StringIO.new
    err = StringIO.new
    status = Lyre::CLI.start(arguments, input:, out:, err:, env:)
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

    it "does not note a variable that is set through a file" do
      profile = fixture("missing_variables")

      assert_equal(
        [0, "#{profile} is valid\n", ""],
        start("check", profile, env: {"CALENDAR_KEY_FILE" => "/run/secrets/calendar", "ORG_ID" => "red"})
      )
    end

    it "prints only that the profile is valid when its variables are set" do
      profile = fixture("valid")

      assert_equal([0, "#{profile} is valid\n", ""], start("check", profile, env: {"CALENDAR_KEY" => "hunter2"}))
    end

    it "notes a model provider's key in a server's auth and returns 0" do
      server = {"url" => "https://a.example", "auth" => {"key" => ["ANTHROPIC_API_KEY"]}}
      profile = mock_profile("mcp" => {"servers" => {"calendar" => server}})
      note = Lyre::Config.check(Lyre::Profile.new(profile)).notes.fetch(0)

      assert_equal([0, "note: #{note}\n#{profile} is valid\n", ""], start("check", profile))
    end

    it "prints usage and returns 2 when config gets no folder" do
      assert_equal([2, "", "lyre: config takes one profile folder\n#{usage}"], start("config"))
    end

    it "prints each problem without the refused value and returns 1 for config" do
      assert_equal(
        [
          1,
          "",
          <<~PROBLEMS
            example/.riffer/settings.json: "mcp.servers.calendar.url" holds a secret; name an environment variable in "auth" instead
            example/.riffer/settings.json: "mcp.servers.calendar.headers.Cookie" holds a secret; name an environment variable in "auth" instead
          PROBLEMS
        ],
        start("config", fixture("secret_problem"))
      )
    end

    it "refuses a secret next to a placeholder without printing it for config" do
      assert_equal(
        [
          1,
          "",
          <<~PROBLEMS
            example/.riffer/settings.json: "mcp.servers.calendar.headers.Authorization" holds a secret; name an environment variable in "auth" instead
          PROBLEMS
        ],
        start("config", fixture("secret_beside_placeholder"))
      )
    end

    it "prints each setting and returns 0 for config, even when variables are unset" do
      profile = fixture("missing_variables")
      report = Lyre::Config::Report.lines(Lyre::Config.read(Lyre::Profile.new(profile)), env: {}, now: Time.now)

      assert_equal([0, "#{report.join("\n")}\n", ""], start("config", profile))
    end

    it "prints the value of no variable for config" do
      _, out, err = start("config", fixture("valid"), env: {"CALENDAR_KEY" => "hunter2"})

      refute_includes(out + err, "hunter2")
    end

    it "prints usage and returns 2 when ask gets no folder" do
      assert_equal([2, "", "lyre: ask takes one profile folder and one question\n#{usage}"], start("ask", "--dev"))
    end

    it "prints usage and returns 2 when ask gets no question" do
      assert_equal(
        [2, "", "lyre: ask takes one profile folder and one question\n#{usage}"],
        start("ask", "--dev", fixture("valid"))
      )
    end

    it "prints usage and returns 2 when the question is blank" do
      assert_equal(
        [2, "", "lyre: ask takes one profile folder and one question\n#{usage}"],
        start("ask", "--dev", fixture("valid"), " ")
      )
    end

    it "prints usage and returns 2 when the question is not one argument" do
      assert_equal(
        [2, "", "lyre: ask takes one profile folder and one question\n#{usage}"],
        start("ask", "--dev", fixture("valid"), "Hello", "there?")
      )
    end

    it "prints usage and returns 2 when the folder to ask does not exist" do
      assert_equal(
        [2, "", "lyre: no such folder: \"no/such/profile\"\n#{usage}"],
        start("ask", "no/such/profile", "Hello?")
      )
    end

    it "refuses to ask a profile that Lyre can write to and returns 1" do
      profile = mock_profile

      assert_equal(
        [1, "", "#{Lyre::Config::ReadOnly.problem(profile)}\n"],
        start("ask", profile, "Hello?", env: {"MOCK_API_KEY" => "x"})
      )
    end

    it "answers from a profile that Lyre can write to with --dev" do
      profile = mock_profile
      status, out, = start("ask", "--dev", profile, "Hello?", env: {"MOCK_API_KEY" => "x"})

      assert_equal([0, "Mock response. \n"], [status, out])
    end

    it "prints usage and returns 2 when chat gets no state folder" do
      [["--dev", fixture("valid")], [fixture("valid"), "--state"]].each do |arguments|
        assert_equal([2, "", "lyre: chat needs --state and a folder\n#{usage}"], start("chat", *arguments))
      end
    end

    it "prints usage and returns 2 when chat gets no profile folder" do
      assert_equal([2, "", "lyre: chat takes one profile folder\n#{usage}"], start("chat", "--state", "state"))
    end

    it "chats with a profile that Lyre can write to with --dev" do
      profile = mock_profile
      status, out, = Dir.mktmpdir do |root|
        arguments = ["--dev", "--state", File.join(root, "state"), profile]
        start("chat", *arguments, env: {"MOCK_API_KEY" => "x"}, input: StringIO.new("Hello?\n"))
      end

      assert_equal([0, "Mock response. \n"], [status, out])
    end

    it "prints usage and returns 2 when serve gets no profile folder" do
      assert_equal([2, "", "lyre: serve takes one profile folder\n#{usage}"], start("serve", "--state", "state"))
    end

    it "backs up the profile and the state" do
      profile = mock_profile("backup" => {"key" => ["BACKUP_KEY"]})
      Dir.mktmpdir do |state|
        Lyre::State.open(state, profile: Lyre::Profile.new(profile), &:itself)
        status, out, err = start("backup", "--state", state, profile, env: {"BACKUP_KEY" => "hunter2"})

        assert_equal([0, true, ""], [status, out.start_with?("{"), err])
      end
    end

    it "prints usage and returns 2 when learned gets no state folder" do
      assert_equal([2, "", "lyre: learned needs --state and a folder\n#{usage}"], start("learned", "log"))
    end

    [%w[list], %w[log 1], %w[undo], %w[undo one], %w[undo 1 2]].each do |action|
      it "prints usage and returns 2 for learned #{action.join(" ")}" do
        assert_equal(
          [2, "", "lyre: learned takes nothing, \"log\", or \"undo\" and the number of a change\n#{usage}"],
          start("learned", "--state", "state", *action)
        )
      end
    end

    it "lists, logs and undoes what Lyre learned" do
      Dir.mktmpdir do |state|
        Lyre::State.open(state, profile: Lyre::Profile.new(mock_profile), &:itself)
        results = [[], ["log"], %w[undo 08]].map { |action| start("learned", "--state", state, *action) }
        nothing = [0, "Lyre has learned nothing yet.\n", ""]

        assert_equal([nothing, nothing, [1, "", "nothing was undone: there is no change 8\n"]], results)
      end
    end

    it "prints usage and returns 2 when mcp gets no state folder" do
      assert_equal([2, "", "lyre: mcp needs --state and a folder\n#{usage}"], start("mcp", "login", "profile"))
    end

    [[], %w[login], %w[logout profile], %w[list calendar profile], %w[login calendar mail profile]].each do |action|
      it "prints usage and returns 2 for mcp #{action.join(" ")}" do
        assert_equal(
          [2, "", "lyre: mcp takes \"login\" or \"logout\", a server and one profile folder\n#{usage}"],
          start("mcp", *action, "--state", "state")
        )
      end
    end

    it "prints usage and returns 2 when the profile folder of mcp does not exist" do
      assert_equal(
        [2, "", "lyre: no such folder: \"calendar\"\n#{usage}"],
        start("mcp", "login", "calendar", "--state", "state")
      )
    end

    it "lists the servers that need a sign-in, and signs in and out" do
      profile = mock_profile
      Dir.mktmpdir do |state|
        Lyre::State.open(state, profile: Lyre::Profile.new(profile), &:itself)
        results = [%w[login], %w[login calendar], %w[logout calendar]].map do |action|
          start("mcp", *action, "--state", state, profile)
        end

        unknown = [1, "", "no MCP server \"calendar\" with \"oauth\" is in the settings\n"]
        none = [0, "No MCP server in the settings has \"oauth\", so none needs a sign-in.\n", ""]

        assert_equal([none, unknown, unknown], results)
      end
    end

    it "restores what it reads" do
      profile = mock_profile("backup" => {"key" => ["BACKUP_KEY"]})
      Dir.mktmpdir do |root|
        result = start("restore", "--state", File.join(root, "state"), profile, env: {"BACKUP_KEY" => "hunter2"})

        assert_equal([1, "", "the backup cannot be restored: it is not a backup of Lyre\n"], result)
      end
    end

    {"login" => {}, "serve" => {"MOCK_API_KEY" => "x"}}.each do |command, env|
      it "starts the matrix channel for #{command}" do
        profile = mock_profile("channels" => {"matrix" => MatrixSettings::WRITTEN})
        _status, _out, err = Dir.mktmpdir do |root|
          start(command, "--dev", "--state", File.join(root, "state"), profile, env:)
        end

        assert_equal(
          "channel \"matrix\" is missing environment variables: LYRE_MATRIX_KEY",
          err.lines(chomp: true).last
        )
      end
    end
  end
end
