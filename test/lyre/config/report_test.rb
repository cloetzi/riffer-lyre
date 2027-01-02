# frozen_string_literal: true

require "test_helper"

describe Lyre::Config::Report do
  let(:file) { "example/.riffer/settings.json" }

  def lines(settings, sources, env: {}, jobs: [])
    Lyre::Config::Report.lines(
      Lyre::Config::Written.new(settings:, sources:, extensions: {}, jobs:, fingerprint: "3f1c"),
      env:,
      now: Time.utc(2026, 12, 26)
    )
  end

  def auth_line(names, env)
    settings = {"mcp" => {"servers" => {"calendar" => {"auth" => {"key" => names}}}}}
    lines(settings, {"mcp.servers.calendar.auth.key" => file}, env:).fetch(0)
  end

  describe ".lines" do
    it "sorts the settings by key path and ends with the fingerprint" do
      assert_equal(
        [
          "extensions.disabled  [\"web_search\"]  _shared/settings.json",
          "model                \"a/b\"           #{file}",
          "fingerprint          3f1c"
        ],
        lines(
          {"model" => "a/b", "extensions" => {"disabled" => ["web_search"]}},
          {"model" => file, "extensions.disabled" => "_shared/settings.json"}
        )
      )
    end

    it "lists the jobs after the settings, with their next run in their own time zone" do
      jobs = ["Asia/Tokyo", "Mars/Olympus"].map do |timezone|
        name = timezone[/\w+\z/].downcase
        Lyre::Schedule::Job.new(
          name:,
          cron: "30 7 * * *",
          prompt: "Hi",
          channel: "matrix",
          timezone:,
          catch_up: 60,
          quiet: false
        )
      end

      sources = {"schedule.tokyo" => "schedule.yml", "schedule.olympus" => "schedule.yml"}

      assert_equal(
        [
          "schedule.tokyo    \"30 7 * * *\"  schedule.yml  next Sun 2026-12-27 07:30 +09:00",
          "schedule.olympus  \"30 7 * * *\"  schedule.yml  this machine doesn't know Mars/Olympus",
          "fingerprint       3f1c"
        ],
        lines({}, sources, jobs:)
      )
    end

    it "lines up the fingerprint when every key is shorter" do
      assert_equal(["model        \"a/b\"  #{file}", "fingerprint  3f1c"], lines({"model" => "a/b"}, {"model" => file}))
    end

    it "prints a header value as written, also when its name has a dot" do
      key = "mcp.servers.calendar.headers.X.Key"
      settings = {"mcp" => {"servers" => {"calendar" => {"headers" => {"X.Key" => "Bearer ${key}"}}}}}

      assert_equal("#{key}  \"Bearer ${key}\"  #{file}", lines(settings, {key => file}).fetch(0))
    end

    it "says when no variable of an auth entry is set" do
      assert_equal(
        "mcp.servers.calendar.auth.key  [\"NEW_KEY\",\"OLD_KEY\"]  #{file}  no variable is set",
        auth_line(%w[NEW_KEY OLD_KEY], {"NEW_KEY" => " "})
      )
    end

    it "names the first set variable of an auth entry without its value" do
      assert_equal(
        "mcp.servers.calendar.auth.key  [\"NEW_KEY\",\"OLD_KEY\",\"LAST_KEY\"]  #{file}  OLD_KEY is set",
        auth_line(%w[NEW_KEY OLD_KEY LAST_KEY], {"OLD_KEY" => "hunter2", "LAST_KEY" => "hunter3"})
      )
    end

    it "says whether the key of a channel's store is set" do
      settings = {"channels" => {"matrix" => {"store_key" => ["LYRE_MATRIX_KEY"]}}}

      assert_equal(
        "channels.matrix.store_key  [\"LYRE_MATRIX_KEY\"]  #{file}  LYRE_MATRIX_KEY is set",
        lines(settings, {"channels.matrix.store_key" => file}, env: {"LYRE_MATRIX_KEY" => "hunter2"}).fetch(0)
      )
    end

    it "says whether the key for backups is set" do
      assert_equal(
        "backup.key   [\"BACKUP_KEY\"]  #{file}  BACKUP_KEY is set",
        lines(
          {"backup" => {"key" => ["BACKUP_KEY"]}},
          {"backup.key" => file},
          env: {"BACKUP_KEY" => "hunter2"}
        )
          .fetch(0)
      )
    end

    it "names the variable that names a file for an auth entry" do
      assert_equal(
        "mcp.servers.calendar.auth.key  [\"NEW_KEY\",\"OLD_KEY\"]  #{file}  OLD_KEY_FILE is set",
        auth_line(%w[NEW_KEY OLD_KEY], {"OLD_KEY_FILE" => "/run/secrets/old_key"})
      )
    end

    it "says whether the secret of a client is set" do
      key = "mcp.servers.calendar.oauth.client_secret"
      settings = {"mcp" => {"servers" => {"calendar" => {"oauth" => {"client_secret" => ["CLIENT"]}}}}}

      assert_equal(
        "#{key}  [\"CLIENT\"]  #{file}  CLIENT is set",
        lines(settings, {key => file}, env: {"CLIENT" => "hunter2"}).fetch(0)
      )
    end

    it "says whether the key of a provider is set" do
      settings = {"providers" => {"local" => {"key" => ["LOCAL_KEY"]}}}

      assert_equal(
        "providers.local.key  [\"LOCAL_KEY\"]  #{file}  LOCAL_KEY is set",
        lines(settings, {"providers.local.key" => file}, env: {"LOCAL_KEY" => "hunter2"}).fetch(0)
      )
    end
  end
end
