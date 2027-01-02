# frozen_string_literal: true

require "test_helper"

describe Lyre::Config::Secrets do
  let(:path) { "example/.riffer/settings.json" }

  def check(server)
    Lyre::Config::Secrets.check({"mcp" => {"servers" => {"calendar" => server}}}, path)
  end

  def holds_a_secret(key)
    "#{path}: \"mcp.servers.calendar.#{key}\" holds a secret; name an environment variable in \"auth\" instead"
  end

  def undeclared(key)
    "#{path}: \"mcp.servers.calendar.#{key}\" has a placeholder for which \"auth\" names no environment variable"
  end

  def misplaced
    "#{path}: \"mcp.servers.calendar.url\" may have placeholders only in its path and in the values of its parameters"
  end

  def not_a_variable_name(key)
    "#{path}: \"mcp.servers.calendar.#{key}\" must list only environment variable names, such as CALENDAR_KEY"
  end

  describe ".check" do
    it "skips an `mcp` that is not a hash" do
      assert_empty(Lyre::Config::Secrets.check({"mcp" => []}, path))
    end

    it "skips `servers` that is not a hash" do
      assert_empty(Lyre::Config::Secrets.check({"mcp" => {"servers" => "hunter2"}}, path))
    end

    it "skips a server that is not a hash" do
      assert_empty(check("hunter2"))
    end

    it "skips a url that is not a string" do
      assert_empty(check({"url" => ["https://user:hunter2@example.com"]}))
    end

    it "accepts a url without credentials" do
      assert_empty(check({"url" => "https://example.com/@me?user=a@b&sort=key&author=me&design=new&%C3%A9=1#token=1"}))
    end

    %w[
      ${key}://example.com/mcp
      https://${key}/mcp
      https://example.com:${key}/mcp
      https://example.com${key}
      https://user:${key}@example.com/mcp
      https://example.com/mcp?${key}=1
      https://example.com/mcp?${key}
      https://example.com/mcp#${key}
      https://${a/${key}
      https://${a/b}/mcp
      ${key}
    ]
      .each do |url|
        it "reports the placeholder in #{url}, which is neither in the path nor in a value" do
          server = {"url" => url, "auth" => {"key" => ["CALENDAR_KEY"], "a/b" => ["CALENDAR_KEY"]}}

          assert_equal([misplaced], check(server))
        end
      end

    %w[
      https://user:hunter2@example.com/mcp
      https://hunter2@example.com
      https://example.com/mcp?api_key=hunter2
      https://example.com/mcp?page=1&accessToken=hunter2
      https://example.com/mcp?CLIENT_SECRET=hunter2#top
      https://example.com/mcp?auth=hunter2
      https://example.com/mcp?authorization=hunter2
      https://example.com/mcp?cookie=hunter2
      https://example.com/mcp?credential=hunter2
      https://example.com/mcp?password=hunter2
      https://example.com/mcp?pwd=hunter2
      https://example.com/mcp?session_id=hunter2
      https://example.com/mcp?signature=hunter2
      https://example.com/mcp?sig=hunter2
      https://example.com/mcp?request_sig=hunter2
      https://example.com/mcp?%6Bey=hunter2
      https://example.com/mcp?api_key=hunter2${key}
      https://example.com/mcp?api_key
      https://example.com/mcp?%zz=hunter2
      https://example.com/mcp?%FF=hunter2
    ]
      .each do |url|
        it "reports the credentials in #{url} without repeating them" do
          assert_equal([holds_a_secret("url")], check({"url" => url}))
        end
      end

    %w[
      https://example.com/${other}/mcp
      https://example.com/mcp?api_key=${other}
    ].each do |url|
      it "reports the placeholder in #{url}, which `auth` does not declare" do
        assert_equal([undeclared("url")], check({"url" => url, "auth" => {"key" => ["CALENDAR_KEY"]}}))
      end
    end

    it "accepts declared placeholders in the path and the parameter values of a url" do
      url = "https://example.com/${key}/v-${key}?api_key=${key}&team=red-${key}#top"

      assert_empty(check({"url" => url, "auth" => {"key" => ["CALENDAR_KEY"]}}))
    end

    it "skips `auth` that is not a hash" do
      assert_empty(check({"auth" => "hunter2"}))
    end

    it "skips an `auth` field that is not an array" do
      assert_empty(check({"auth" => {"key" => "hunter2"}}))
    end

    it "skips an `auth` entry that is not a string" do
      assert_empty(check({"auth" => {"key" => [42, "CALENDAR_KEY"]}}))
    end

    %W[hunter2 1PASSWORD CALENDAR-KEY CALENDAR_KEY\nhunter2].each do |entry|
      it "reports the `auth` entry #{entry.inspect} without repeating it" do
        assert_equal([not_a_variable_name("auth.key")], check({"auth" => {"key" => ["CALENDAR_KEY", entry]}}))
      end
    end

    it "reports the secret of a client in place of its variable, without repeating it" do
      assert_equal([not_a_variable_name("oauth.client_secret")], check({"oauth" => {"client_secret" => ["hunter2"]}}))
    end

    it "skips `headers` that is not a hash" do
      assert_empty(check({"headers" => ["hunter2"]}))
    end

    it "skips a header that is not a string" do
      assert_empty(check({"headers" => {"Authorization" => 42}}))
    end

    %w[
      Authorization
      proxy-authorization
      X-Authorisation
      Cookie
      X-API-Key
      X-Access-Token
      Client-Secret
      X-Auth
      X-Password
      X-Pwd
      X-Credential
      X-Signature
      X-Sig
      X-Session
    ]
      .each do |name|
        it "reports a literal #{name} header without repeating it" do
          assert_equal([holds_a_secret("headers.#{name}")], check({"headers" => {name => "Bearer hunter2"}}))
        end
      end

    it "reports a header name with a line break on one line" do
      assert_equal([holds_a_secret("headers.X-Key\\nAccept")], check({"headers" => {"X-Key\nAccept" => "hunter2"}}))
    end

    [
      ["Authorization", "Bearer hunter2${key}"],
      ["Authorization", "Bearer ${key}hunter2"],
      ["Authorization", "hunter2 ${key}"],
      ["Cookie", "session=hunter2; theme=${key}"]
    ].each do |name, value|
      it "reports the literal text in #{name}: #{value} without repeating it" do
        server = {"auth" => {"key" => ["CALENDAR_KEY"]}, "headers" => {name => value}}

        assert_equal([holds_a_secret("headers.#{name}")], check(server))
      end
    end

    it "reports literal text before an undeclared placeholder" do
      assert_equal(
        [holds_a_secret("headers.Authorization")],
        check({"headers" => {"Authorization" => "Bearer hunter2${key}"}})
      )
    end

    [
      ["Authorization", "bearer ${key}"],
      ["Authorization", "Token token=\"${key}\""],
      ["Authorization", "${key}:${key}"],
      ["X-Api-Key", "${key}"],
      ["Cookie", "session=${key}; theme=${key}"],
      ["X-Team", "team-${key}"]
    ].each do |name, value|
      it "accepts #{name}: #{value}" do
        assert_empty(check({"auth" => {"key" => ["CALENDAR_KEY"]}, "headers" => {name => value}}))
      end
    end

    %w[Accept User-Agent X-Author X-Design].each do |name|
      it "accepts a literal value in #{name}" do
        assert_empty(check({"headers" => {name => "example"}}))
      end
    end

    it "reports a placeholder `auth` does not declare without repeating it" do
      server = {"auth" => {"key" => ["CALENDAR_KEY"]}, "headers" => {"X-Team" => "${key} ${hunter2}"}}

      assert_equal([undeclared("headers.X-Team")], check(server))
    end

    it "reports a placeholder whose `auth` field lists no variable" do
      server = {"auth" => {"key" => []}, "headers" => {"Authorization" => "Bearer ${key}"}}

      assert_equal([undeclared("headers.Authorization")], check(server))
    end

    it "accepts a placeholder `auth` declares" do
      server = {"auth" => {"key" => ["CALENDAR_KEY"]}, "headers" => {"Authorization" => "Bearer ${key}"}}

      assert_empty(check(server))
    end

    it "skips a provider that is not a hash" do
      assert_empty(Lyre::Config::Secrets.check({"providers" => {"local" => "hunter2"}}, path))
    end

    it "reports a placeholder in the url of a provider" do
      provider = {"url" => "https://a.example/${key}/v1", "key" => ["LOCAL_KEY"]}

      assert_equal(
        ["#{path}: \"providers.local.url\" may not have a placeholder; the key goes in \"key\""],
        Lyre::Config::Secrets.check({"providers" => {"local" => provider}}, path)
      )
    end

    it "reports a secret in a parameter of a provider's url" do
      assert_equal(
        ["#{path}: \"providers.local.url\" holds a secret; name an environment variable in \"key\" instead"],
        Lyre::Config::Secrets.check({"providers" => {"local" => {"url" => "https://a.example?key=hunter2"}}}, path)
      )
    end

    it "reports the key of a channel's store without repeating it" do
      channel = {"store_key" => ["hunter2"]}

      assert_equal(
        ["#{path}: \"channels.matrix.store_key\" must list only environment variable names, such as CALENDAR_KEY"],
        Lyre::Config::Secrets.check({"channels" => {"matrix" => channel}}, path)
      )
    end

    it "reports the key for backups without repeating it" do
      assert_equal(
        ["#{path}: \"backup.key\" must list only environment variable names, such as CALENDAR_KEY"],
        Lyre::Config::Secrets.check({"backup" => {"key" => ["hunter2"]}}, path)
      )
    end

    it "reports the secrets of a provider without repeating them" do
      provider = {"url" => "https://hunter2@example.com", "key" => ["hunter2"]}

      assert_equal(
        [
          "#{path}: \"providers.local.url\" holds a secret; name an environment variable in \"key\" instead",
          "#{path}: \"providers.local.key\" must list only environment variable names, such as CALENDAR_KEY"
        ],
        Lyre::Config::Secrets.check({"providers" => {"local" => provider}}, path)
      )
    end

    it "reports every problem of every server" do
      settings = {
        "mcp" => {
          "servers" => {
            "calendar" => {
              "url" => "https://hunter2@example.com",
              "auth" => {"key" => ["hunter2"]},
              "headers" => {"Cookie" => "hunter2"}
            },
            "mail" => {"headers" => {"Cookie" => "hunter2"}}
          }
        }
      }

      assert_equal(
        [
          holds_a_secret("url"),
          not_a_variable_name("auth.key"),
          holds_a_secret("headers.Cookie"),
          holds_a_secret("headers.Cookie").sub("calendar", "mail")
        ],
        Lyre::Config::Secrets.check(settings, path)
      )
    end
  end

  describe ".fields" do
    it "lists each field that the url and the headers use once" do
      fields = Lyre::Config::Secrets.fields(
        url: "https://example.com/${team}?api_key=${key}",
        headers: {"Authorization" => "Bearer ${key}", "X-Org" => "${org}"}
      )

      assert_equal(%w[team key org], fields)
    end
  end

  describe ".fill" do
    let(:url) { "https://example.com/mcp" }
    let(:headers) { {"Authorization" => "Bearer ${key}"} }
    let(:auth) { {"key" => %w[CALENDAR_KEY SHARED_KEY]} }

    def fill(env, url: self.url(), headers: self.headers(), auth: self.auth())
      Lyre::Config::Secrets.fill(server: "calendar", url:, headers:, auth:, env:)
    end

    def resolve(env, **)
      filled, problems = fill(env, **)
      [filled.headers, problems]
    end

    it "names the server and every variable that is missing" do
      assert_equal(
        [{}, ["server \"calendar\" is missing environment variables: CALENDAR_KEY or SHARED_KEY, ORG_ID"]],
        resolve(
          {"USER_ID" => "7"},
          headers: {"Authorization" => "${key}", "X-Org" => "${user}/${org}", "X-Key" => "${key}"},
          auth: {**auth, "user" => ["USER_ID"], "org" => ["ORG_ID"]}
        )
      )
    end

    it "treats a blank variable as missing" do
      assert_equal(
        [{}, ["server \"calendar\" is missing environment variables: CALENDAR_KEY or SHARED_KEY"]],
        resolve({"CALENDAR_KEY" => "", "SHARED_KEY" => " \n"})
      )
    end

    it "does not repeat an `auth` entry that is not a variable name" do
      assert_equal(
        [{}, ["server \"calendar\" is missing environment variables: CALENDAR_KEY or (not a variable name)"]],
        resolve({}, auth: {"key" => %w[CALENDAR_KEY hunter2]})
      )
    end

    it "takes the first variable listed when several are set" do
      assert_equal(
        [{"Authorization" => "Bearer first"}, []],
        resolve({"SHARED_KEY" => "second", "CALENDAR_KEY" => "first"})
      )
    end

    it "passes over a blank variable for the next one" do
      assert_equal(
        [{"Authorization" => "Bearer second"}, []],
        resolve({"CALENDAR_KEY" => " ", "SHARED_KEY" => "second"})
      )
    end

    it "fills in a secret exactly as it is" do
      assert_equal([{"Authorization" => "Bearer \\0${key}"}, []], resolve({"CALENDAR_KEY" => "\\0${key}"}))
    end

    it "percent-encodes a secret in the url" do
      filled, = fill({"CALENDAR_KEY" => "a/b c&d%"}, url: "https://example.com/${key}/mcp?api_key=${key}")

      assert_equal("https://example.com/a%2Fb%20c%26d%25/mcp?api_key=a%2Fb%20c%26d%25", filled.url)
    end

    it "lists every secret it filled in, as it is in the environment" do
      filled, = fill(
        {"CALENDAR_KEY" => "a/b", "ORG_ID" => "7", "UNUSED" => "x"},
        url: "https://example.com/${org}/mcp",
        auth: {**auth, "org" => ["ORG_ID"], "unused" => ["UNUSED"]}
      )

      assert_equal(["7", "a/b"], filled.secrets)
    end

    it "ignores a missing variable that no header uses" do
      assert_equal([{"Accept" => "text/plain"}, []], resolve({}, headers: {"Accept" => "text/plain"}))
    end
  end

  describe ".resolve_key" do
    def resolve(env)
      Lyre::Config::Secrets.resolve_key("provider", "local", names: %w[LOCAL_KEY SHARED_KEY], env:)
    end

    it "names the provider and every variable when none is set" do
      assert_equal(
        [nil, ["provider \"local\" is missing environment variables: LOCAL_KEY or SHARED_KEY"]],
        resolve({"LOCAL_KEY" => " "})
      )
    end

    it "takes the first variable that is set" do
      assert_equal(["second", []], resolve({"LOCAL_KEY" => "", "SHARED_KEY" => "second"}))
    end
  end

  describe ".set?" do
    it "is false for a variable that is not in the environment" do
      refute(Lyre::Config::Secrets.set?("CALENDAR_KEY", {}))
    end

    it "is false for a blank variable" do
      refute(Lyre::Config::Secrets.set?("CALENDAR_KEY", {"CALENDAR_KEY" => " \n"}))
    end

    it "is true for a variable with a value" do
      assert(Lyre::Config::Secrets.set?("CALENDAR_KEY", {"CALENDAR_KEY" => "hunter2"}))
    end
  end
end
