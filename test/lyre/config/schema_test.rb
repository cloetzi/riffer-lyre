# frozen_string_literal: true

require "test_helper"
require "support/matrix_settings"

describe Lyre::Config::Schema do
  let(:path) { "example/.riffer/settings.json" }
  let(:shared_path) { "_shared/settings.json" }

  def check(settings, sources)
    Lyre::Config::Schema.check(settings, sources)
  end

  def sources_for(*keys)
    keys.to_h { |key| [key, path] }
  end

  def check_server(server, *keys, name: "calendar")
    settings = {"model" => "mock/model", "mcp" => {"servers" => {name => server}}}
    sources = sources_for("model", *keys.map { |key| "mcp.servers.#{name}.#{key}" })
    check(settings, sources)
  end

  def check_matrix(changes, *keys)
    sources = sources_for("model", *keys.map { |key| "channels.matrix.#{key}" })
    check({"model" => "mock/model", "channels" => {"matrix" => MatrixSettings::WRITTEN.merge(changes)}}, sources)
  end

  def check_provider(provider, *keys, name: "local")
    sources = sources_for("model", *keys.map { |key| "providers.#{name}.#{key}" })
    check({"model" => "mock/model", "providers" => {name => provider}}, sources)
  end

  describe ".check" do
    it "reports a plain value where a hash belongs" do
      settings = {"model" => "mock/model", "mcp" => []}

      assert_equal(["#{path}: \"mcp\" must be a hash"], check(settings, sources_for("model", "mcp")))
    end

    it "reports a server that is not a hash" do
      settings = {"model" => "mock/model", "mcp" => {"servers" => {"calendar" => 42}}}

      assert_equal(
        ["#{path}: \"mcp.servers.calendar\" must be a hash"],
        check(settings, sources_for("model", "mcp.servers.calendar"))
      )
    end

    it "reports a hash where a plain value belongs" do
      settings = {"model" => {"provider" => "mock/model"}}

      assert_equal(
        ["#{path}: \"model\" must be a string of the form \"provider/name\""],
        check(settings, sources_for("model.provider"))
      )
    end

    it "reports an unknown key at the top level" do
      settings = {"model" => "mock/model", "modell" => "mock/model"}

      assert_equal(
        ["#{path}: unknown key \"modell\""],
        check(settings, sources_for("model", "modell"))
      )
    end

    it "reports a channel that Lyre does not have" do
      settings = {"model" => "mock/model", "channels" => {"matirx" => {"allowed" => ["@owner"]}}}

      assert_equal(
        ["#{path}: unknown key \"channels.matirx\""],
        check(settings, sources_for("model", "channels.matirx.allowed"))
      )
    end

    it "reports an unknown key inside a server" do
      assert_equal(
        ["#{path}: unknown key \"mcp.servers.calendar.timout\""],
        check_server({"url" => "https://a.example", "timout" => 5}, "url", "timout")
      )
    end

    it "reports an unknown key once per file that defines it" do
      settings = {"model" => "mock/model", "mcp" => {"serverz" => {"url" => "https://a.example", "timeout" => 1}}}
      sources = {"model" => path, "mcp.serverz.url" => shared_path, "mcp.serverz.timeout" => path}

      assert_equal(
        ["#{shared_path}: unknown key \"mcp.serverz\"", "#{path}: unknown key \"mcp.serverz\""],
        check(settings, sources)
      )
    end

    it "reports a server name with characters outside letters, digits, - and _" do
      assert_equal(
        ["#{path}: \"mcp.servers.cal.endar\" must use only letters, digits, \"-\" and \"_\""],
        check_server({"url" => "https://a.example"}, "url", name: "cal.endar")
      )
    end

    it "reports a model that is not a string" do
      assert_equal(
        ["#{path}: \"model\" must be a string of the form \"provider/name\""],
        check({"model" => 42}, sources_for("model"))
      )
    end

    it "reports a model that is not a provider/name string, without repeating the value" do
      assert_equal(
        ["#{path}: \"model\" must be a string of the form \"provider/name\""],
        check({"model" => "hunter2"}, sources_for("model"))
      )
    end

    it "reports a model whose provider does not exist" do
      assert_equal(
        ["#{path}: \"model\" names an unknown provider \"nowhere\""],
        check({"model" => "nowhere/model"}, sources_for("model"))
      )
    end

    it "reports a timezone that is not the name of one" do
      problems = ["../../etc/passwd", "America/", "New York", 5].flat_map do |timezone|
        check({"model" => "mock/model", "timezone" => timezone}, sources_for("model", "timezone"))
      end

      assert_equal(
        ["#{path}: \"timezone\" must be the name of a time zone, such as \"America/New_York\""] * 4,
        problems
      )
    end

    it "reports a role's model with an unknown provider" do
      settings = {"model" => "mock/model", "models" => {"review" => {"model" => "nowhere/model"}}}

      assert_equal(
        ["#{path}: \"models.review.model\" names an unknown provider \"nowhere\""],
        check(settings, sources_for("model", "models.review.model"))
      )
    end

    it "reports a role that is not an object once" do
      settings = {"model" => "mock/model", "models" => {"review" => "mock/big"}}

      assert_equal(
        ["#{path}: \"models.review\" must be a hash"],
        check(settings, sources_for("model", "models.review"))
      )
    end

    it "reports a speech model whose provider has no url, also one that Lyre knows" do
      problems = %w[nowhere/whisper openai/whisper-1].flat_map do |model|
        settings = {"model" => "mock/model", "models" => {"speech" => {"model" => model}}}
        check(settings, sources_for("model", "models.speech.model"))
      end

      problem = "must name a provider under \"providers\", because only those have a \"url\""

      assert_equal(["#{path}: \"models.speech.model\" #{problem}"] * 2, problems)
    end

    it "reports a speech role without a model" do
      settings = {"model" => "mock/model", "models" => {"speech" => {}}}

      assert_equal(["missing key \"models.speech.model\""], check(settings, sources_for("model")))
    end

    it "reports a wait for speech that is not positive, and a reasoning for it" do
      speech = {"model" => "local/whisper-1", "timeout" => 0, "reasoning" => "low"}
      providers = {"local" => {"url" => "https://a.example"}}
      settings = {"model" => "mock/model", "providers" => providers, "models" => {"speech" => speech}}

      assert_equal(
        [
          "#{path}: \"models.speech.timeout\" must be a positive number",
          "#{path}: unknown key \"models.speech.reasoning\""
        ],
        check(settings, sources_for("model", "models.speech.timeout", "models.speech.reasoning"))
      )
    end

    it "reports a model whose provider is not under providers" do
      provider = {"url" => "https://a.example"}
      settings = {"model" => "nowhere/model", "providers" => {"local" => provider}}

      assert_equal(
        ["#{path}: \"model\" names an unknown provider \"nowhere\""],
        check(settings, sources_for("model", "providers.local.url"))
      )
    end

    it "accepts a model whose provider is under providers" do
      settings = {"model" => "local/qwen", "providers" => {"local" => {"url" => "https://a.example"}}}

      assert_empty(check(settings, sources_for("model", "providers.local.url")))
    end

    it "reports a reasoning that is not a string" do
      settings = {"model" => "mock/model", "reasoning" => 42}

      assert_equal(
        ["#{path}: \"reasoning\" must be one of \"off\", \"low\", \"medium\", \"high\", \"xhigh\", \"max\""],
        check(settings, sources_for("model", "reasoning"))
      )
    end

    it "reports a reasoning level that is not known" do
      settings = {"model" => "mock/model", "reasoning" => "maximum"}

      assert_equal(
        ["#{path}: \"reasoning\" must be one of \"off\", \"low\", \"medium\", \"high\", \"xhigh\", \"max\""],
        check(settings, sources_for("model", "reasoning"))
      )
    end

    it "reports a max_steps that is not a positive integer" do
      assert_equal(
        ["#{path}: \"max_steps\" must be a positive integer"],
        check({"model" => "mock/model", "max_steps" => 0}, sources_for("model", "max_steps"))
      )
    end

    it "reports a recall.max_results that is not a positive integer" do
      assert_equal(
        ["#{path}: \"recall.max_results\" must be a positive integer"],
        check({"model" => "mock/model", "recall" => {"max_results" => 0}}, sources_for("model", "recall.max_results"))
      )
    end

    ["sandbox", "http://sandbox:4000", "sandbox:0", "sandbox:70000", "[sandbox]:4000", "a b:1", 4000].each do |address|
      it "reports a sandbox.address of #{address.inspect}" do
        assert_equal(
          ["#{path}: \"sandbox.address\" must be a host and a port, such as \"sandbox:4000\""],
          check({"model" => "mock/model", "sandbox" => {"address" => address}}, sources_for("model", "sandbox.address"))
        )
      end
    end

    it "reports an episodes.idle_hours that is not a positive number" do
      assert_equal(
        ["#{path}: \"episodes.idle_hours\" must be a positive number"],
        check({"model" => "mock/model", "episodes" => {"idle_hours" => 0}}, sources_for("model", "episodes.idle_hours"))
      )
    end

    [-1, 1.5].each do |count|
      it "reports an episodes.carry_messages of #{count}" do
        assert_equal(
          ["#{path}: \"episodes.carry_messages\" must be a whole number, 0 or more"],
          check(
            {"model" => "mock/model", "episodes" => {"carry_messages" => count}},
            sources_for("model", "episodes.carry_messages")
          )
        )
      end
    end

    it "reports an episodes.max_tokens that is not a positive integer" do
      assert_equal(
        ["#{path}: \"episodes.max_tokens\" must be a positive integer"],
        check({"model" => "mock/model", "episodes" => {"max_tokens" => 0}}, sources_for("model", "episodes.max_tokens"))
      )
    end

    it "reports an approvals.timeout that is not a positive number" do
      assert_equal(
        ["#{path}: \"approvals.timeout\" must be a positive number"],
        check({"model" => "mock/model", "approvals" => {"timeout" => 0}}, sources_for("model", "approvals.timeout"))
      )
    end

    it "reports a provider without a url" do
      assert_equal(["missing key \"providers.local.url\""], check_provider({"key" => ["LOCAL_KEY"]}, "key"))
    end

    it "reports a provider url that is not a url" do
      assert_equal(
        ["#{path}: \"providers.local.url\" must be an \"http://\" or \"https://\" URL"],
        check_provider({"url" => "localhost:8080"}, "url")
      )
    end

    it "reports a provider insecure_http that is not a boolean" do
      assert_equal(
        ["#{path}: \"providers.local.insecure_http\" must be a boolean"],
        check_provider({"url" => "https://a.example", "insecure_http" => "yes"}, "url", "insecure_http")
      )
    end

    it "reports a provider key without a variable" do
      assert_equal(
        ["#{path}: \"providers.local.key\" must name at least one environment variable"],
        check_provider({"url" => "https://a.example", "key" => []}, "url", "key")
      )
    end

    it "reports a provider key that is not an array of strings" do
      assert_equal(
        ["#{path}: \"providers.local.key\" must be an array of strings"],
        check_provider({"url" => "https://a.example", "key" => "LOCAL_KEY"}, "url", "key")
      )
    end

    it "reports provider options that are not an object" do
      assert_equal(
        ["#{path}: \"providers.local.options\" must be an object"],
        check_provider({"url" => "https://a.example", "options" => ["top_k"]}, "url", "options")
      )
    end

    it "reports provider options that Lyre sends itself" do
      options = {"stream" => false, "top_k" => 20, "model" => "other"}

      assert_equal(
        ["#{path}: \"providers.local.options\" may not set what Lyre sends itself: \"stream\", \"model\""],
        check_provider({"url" => "https://a.example", "options" => options}, "url", "options")
      )
    end

    it "reports a plain http url of a provider without insecure_http" do
      assert_equal(
        ["#{path}: \"providers.local.url\" must use \"https://\" or set \"insecure_http\": true"],
        check_provider({"url" => "http://a.example"}, "url")
      )
    end

    it "reports a provider with the name of one that riffer has" do
      assert_equal(
        ["#{path}: \"providers.anthropic\" is a provider that Lyre already knows; use another name"],
        check_provider({"url" => "https://a.example"}, "url", name: "anthropic")
      )
    end

    it "reports a provider name with characters outside letters, digits, - and _" do
      assert_equal(
        ["#{path}: \"providers.lo/cal\" must use only letters, digits, \"-\" and \"_\""],
        check_provider({"url" => "https://a.example"}, "url", name: "lo/cal")
      )
    end

    it "accepts a provider with a plain http url, insecure_http, a key and options" do
      provider = {
        "url" => "http://a.example/v1",
        "insecure_http" => true,
        "key" => ["LOCAL_KEY"],
        "options" => {"top_k" => 20}
      }

      assert_empty(check_provider(provider, *provider.keys))
    end

    it "reports a learning.memory that is no known way to learn" do
      settings = {"model" => "mock/model", "learning" => {"memory" => "ask"}}

      assert_equal(
        ["#{path}: \"learning.memory\" must be one of \"auto\", \"off\""],
        check(settings, sources_for("model", "learning.memory"))
      )
    end

    it "reports a learning.skills that is no known way to learn" do
      settings = {"model" => "mock/model", "learning" => {"skills" => "on"}}

      assert_equal(
        ["#{path}: \"learning.skills\" must be one of \"ask\", \"auto\", \"off\""],
        check(settings, sources_for("model", "learning.skills"))
      )
    end

    it "reports an extensions.disabled that is not an array" do
      settings = {"model" => "mock/model", "extensions" => {"disabled" => "skills"}}

      assert_equal(
        ["#{path}: \"extensions.disabled\" must be an array of strings"],
        check(settings, sources_for("model", "extensions.disabled"))
      )
    end

    it "reports an extensions.disabled entry that is not a string" do
      settings = {"model" => "mock/model", "extensions" => {"disabled" => ["skills", 42]}}

      assert_equal(
        ["#{path}: \"extensions.disabled\" must be an array of strings"],
        check(settings, sources_for("model", "extensions.disabled"))
      )
    end

    it "reports every extensions.disabled entry that names no extension" do
      settings = {"model" => "mock/model", "extensions" => {"disabled" => %w[persnoa skills web]}}

      assert_equal(
        ["#{path}: \"extensions.disabled\" names unknown extensions: \"persnoa\", \"web\""],
        check(settings, sources_for("model", "extensions.disabled"))
      )
    end

    it "reports a url that is not a string" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.url\" must be an \"http://\" or \"https://\" URL"],
        check_server({"url" => 42}, "url")
      )
    end

    it "reports a url that is neither http nor https" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.url\" must be an \"http://\" or \"https://\" URL"],
        check_server({"url" => "ftp://a.example"}, "url")
      )
    end

    ["https://a b/mcp", "https://", "https:///mcp", "https://a.example/{key}"].each do |url|
      it "reports the unusable url #{url}, without repeating it" do
        assert_equal(
          ["#{path}: \"mcp.servers.calendar.url\" must be an \"http://\" or \"https://\" URL"],
          check_server({"url" => url}, "url")
        )
      end
    end

    it "accepts a url with placeholders" do
      assert_empty(check_server({"url" => "https://a.example/${key}/mcp?api_key=${my key}"}, "url"))
    end

    it "reports an insecure_http that is not a boolean" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.insecure_http\" must be a boolean"],
        check_server({"url" => "https://a.example", "insecure_http" => "yes"}, "url", "insecure_http")
      )
    end

    it "reports an auth field that is not an array of strings" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.auth.key\" must be an array of strings"],
        check_server({"url" => "https://a.example", "auth" => {"key" => "CALENDAR_KEY"}}, "url", "auth.key")
      )
    end

    it "reports a header that is not a string" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.headers.X-Team\" must be a string"],
        check_server({"url" => "https://a.example", "headers" => {"X-Team" => 42}}, "url", "headers.X-Team")
      )
    end

    ["X Team", "X-Team\nAccept", "X-Team:", ""].each do |name|
      it "reports the header name #{name.inspect} on one line" do
        assert_equal(
          [
            "#{path}: #{"mcp.servers.calendar.headers.#{name}".inspect} " \
              "must use only the characters allowed in a header name"
          ],
          check_server({"url" => "https://a.example", "headers" => {name => "red"}}, "url", "headers.#{name}")
        )
      end
    end

    it "reports a header value with a line break, without repeating it" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.headers.X-Team\" must not contain control characters"],
        check_server({"url" => "https://a.example", "headers" => {"X-Team" => "red\nblue"}}, "url", "headers.X-Team")
      )
    end

    it "reports an `oauth` that is not a hash" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.oauth\" must be a hash"],
        check_server({"url" => "https://a.example", "oauth" => true}, "url", "oauth")
      )
    end

    {
      "client_id" => [" ", "must be a string that is not empty"],
      "client_secret" => [[], "must name at least one environment variable"],
      "scopes" => [["read", "write all"], "must be an array of scopes, each without spaces"]
    }.each do |key, (value, problem)|
      it "reports a wrong #{key}" do
        oauth = {"client_id" => "lyre", key => value}

        assert_equal(
          ["#{path}: \"mcp.servers.calendar.oauth.#{key}\" #{problem}"],
          check_server({"url" => "https://a.example", "oauth" => oauth}, "url", "oauth.client_id", "oauth.#{key}")
        )
      end
    end

    it "reports a client_secret without a client_id" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.oauth\" has a \"client_secret\" but no \"client_id\""],
        check_server(
          {"url" => "https://a.example", "oauth" => {"client_secret" => ["KEY"]}},
          "url",
          "oauth.client_secret"
        )
      )
    end

    it "reports an `oauth` beside an authorization header" do
      server = {"url" => "https://a.example", "oauth" => {}, "headers" => {"X-Team" => "a", "authorization" => "b"}}

      assert_equal(
        ["#{path}: \"mcp.servers.calendar.oauth\" can't be used together with an \"Authorization\" header"],
        check_server(server, "url", "oauth", "headers.X-Team", "headers.authorization")
      )
    end

    it "reports an `oauth` with a plain http url, also with insecure_http" do
      server = {"url" => "http://a.example/${team}", "insecure_http" => true, "oauth" => {}}

      assert_equal(
        [
          "#{path}: \"mcp.servers.calendar.oauth\" needs an \"https://\" url, so that nobody can read the token"
        ],
        check_server(server, "url", "insecure_http", "oauth")
      )
    end

    it "reports only the url when that is none, beside an `oauth`" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.url\" must be an \"http://\" or \"https://\" URL"],
        check_server({"url" => "a.example", "oauth" => {}}, "url", "oauth")
      )
    end

    it "accepts an `oauth` with a client and scopes, and with a loopback address" do
      oauth = {"client_id" => "lyre", "client_secret" => ["KEY"], "scopes" => %w[read write:all]}
      loopback = {"url" => "http://127.0.0.1:3000/mcp", "insecure_http" => true, "oauth" => oauth}

      assert_empty(
        [{"url" => "https://a.example", "oauth" => {}}, loopback].flat_map { |server| check_server(server) }
      )
    end

    it "reports tools lists that are not arrays of strings" do
      assert_equal(
        [
          "#{path}: \"mcp.servers.calendar.tools.allow\" must be an array of strings",
          "#{path}: \"mcp.servers.calendar.tools.ask\" must be an array of strings"
        ],
        check_server(
          {"url" => "https://a.example", "tools" => {"allow" => "event*", "ask" => 42}},
          "url",
          "tools.allow",
          "tools.ask"
        )
      )
    end

    it "reports a timeout that is not a number" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.timeout\" must be a positive number"],
        check_server({"url" => "https://a.example", "timeout" => "soon"}, "url", "timeout")
      )
    end

    it "reports a timeout that is not positive" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.timeout\" must be a positive number"],
        check_server({"url" => "https://a.example", "timeout" => 0}, "url", "timeout")
      )
    end

    it "reports a timeout that is not finite" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.timeout\" must be a positive number"],
        check_server({"url" => "https://a.example", "timeout" => Float::INFINITY}, "url", "timeout")
      )
    end

    it "reports a max_result that is not an integer" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.max_result\" must be a positive integer"],
        check_server({"url" => "https://a.example", "max_result" => 1.5}, "url", "max_result")
      )
    end

    it "reports a max_result that is not positive" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.max_result\" must be a positive integer"],
        check_server({"url" => "https://a.example", "max_result" => 0}, "url", "max_result")
      )
    end

    it "reports a missing model" do
      assert_equal(["missing key \"model\""], check({"reasoning" => "high"}, sources_for("reasoning")))
    end

    it "reports a missing url" do
      assert_equal(
        ["missing key \"mcp.servers.calendar.url\""],
        check_server({"timeout" => 5}, "timeout")
      )
    end

    it "reports a plain http url without insecure_http" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.url\" must use \"https://\" or set \"insecure_http\": true"],
        check_server({"url" => "http://a.example"}, "url")
      )
    end

    it "reports a plain http url whose scheme is in capitals" do
      assert_equal(
        ["#{path}: \"mcp.servers.calendar.url\" must use \"https://\" or set \"insecure_http\": true"],
        check_server({"url" => "HTTP://a.example"}, "url")
      )
    end

    it "accepts a plain http url with insecure_http" do
      assert_empty(check_server({"url" => "http://a.example", "insecure_http" => true}, "url", "insecure_http"))
    end

    it "reports two problems together" do
      assert_equal(
        [
          "#{path}: unknown key \"mcp.servers.calendar.timout\"",
          "#{path}: \"mcp.servers.calendar.timeout\" must be a positive number"
        ],
        check_server({"url" => "https://a.example", "timout" => 5, "timeout" => 0}, "url", "timout", "timeout")
      )
    end

    {
      "homeserver" => [
        ["matrix.example.org", "https://a.example/path", "https://key@a.example", "https://${HOST}", 5],
        "must be the address of a homeserver, such as \"https://matrix.example.org\""
      ],
      "user" => [["lyre", "@lyre", 5], "must be a Matrix user, such as \"@name:example.org\""],
      "allowed" => [
        ["@owner:example.org", ["@owner"]],
        "must be an array of Matrix users, such as \"@name:example.org\""
      ],
      "store_key" => [[[]], "must name at least one environment variable"]
    }.each do |key, (values, problem)|
      it "refuses a wrong #{key} of the matrix channel" do
        reported = values.map { |value| check_matrix({key => value}, key) }

        assert_equal(values.map { ["#{path}: \"channels.matrix.#{key}\" #{problem}"] }, reported)
      end
    end

    it "refuses a plain http homeserver without insecure_http" do
      assert_equal(
        ["#{path}: \"channels.matrix.homeserver\" must use \"https://\" or set \"insecure_http\": true"],
        check_matrix({"homeserver" => "http://a.example"}, "homeserver")
      )
    end

    it "accepts well-formed settings" do
      settings = {
        "model" => "anthropic/claude-sonnet-4-5",
        "reasoning" => "high",
        "models" => {"review" => {"model" => "mock/big", "reasoning" => "max"}},
        "timezone" => "America/New_York",
        "max_steps" => 20,
        "episodes" => {"idle_hours" => 0.5, "carry_messages" => 0, "max_tokens" => 9000},
        "approvals" => {"timeout" => 600},
        "learning" => {"memory" => "off", "skills" => "auto"},
        "memory" => {"max_chars" => 2000},
        "schedule" => {"chat_jobs" => false, "offers" => false},
        "backup" => {"key" => %w[BACKUP_KEY]},
        "extensions" => {"disabled" => %w[mcp skills]},
        "sandbox" => {"address" => "sandbox:4000"},
        "channels" => {"matrix" => MatrixSettings::WRITTEN},
        "mcp" => {
          "servers" => {
            "calendar" => {
              "url" => "https://calendar.example/mcp",
              "insecure_http" => false,
              "auth" => {"key" => %w[CALENDAR_KEY SHARED_KEY]},
              "headers" => {"Accept" => "application/json"},
              "tools" => {"allow" => %w[event*], "ask" => %w[delete_*]},
              "timeout" => 30,
              "max_result" => 10_000
            },
            "mail" => {"url" => "http://localhost:3000/mcp", "insecure_http" => true}
          }
        }
      }
      sources = sources_for(
        "model",
        "reasoning",
        "models.review.model",
        "models.review.reasoning",
        "timezone",
        "max_steps",
        "episodes.idle_hours",
        "episodes.carry_messages",
        "episodes.max_tokens",
        "approvals.timeout",
        "learning.memory",
        "learning.skills",
        "sandbox.address",
        "memory.max_chars",
        "schedule.chat_jobs",
        "schedule.offers",
        "backup.key",
        "extensions.disabled",
        "channels.matrix.homeserver",
        "channels.matrix.user",
        "channels.matrix.allowed",
        "channels.matrix.store_key",
        "mcp.servers.calendar.url",
        "mcp.servers.calendar.insecure_http",
        "mcp.servers.calendar.auth.key",
        "mcp.servers.calendar.headers.Accept",
        "mcp.servers.calendar.tools.allow",
        "mcp.servers.calendar.tools.ask",
        "mcp.servers.calendar.timeout",
        "mcp.servers.calendar.max_result",
        "mcp.servers.mail.url",
        "mcp.servers.mail.insecure_http"
      )

      assert_empty(check(settings, sources))
    end
  end
end
