# frozen_string_literal: true

require "test_helper"

describe Lyre::Config::Report do
  let(:file) { "example/.riffer/settings.json" }

  def lines(settings, sources, env: {})
    Lyre::Config::Report.lines(
      Lyre::Config::Written.new(settings:, sources:, instructions: Lyre::Instructions::NONE, fingerprint: "3f1c"),
      env:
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

    it "names the variable that names a file for an auth entry" do
      assert_equal(
        "mcp.servers.calendar.auth.key  [\"NEW_KEY\",\"OLD_KEY\"]  #{file}  OLD_KEY_FILE is set",
        auth_line(%w[NEW_KEY OLD_KEY], {"OLD_KEY_FILE" => "/run/secrets/old_key"})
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
