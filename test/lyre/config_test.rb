# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/matrix_settings"
require "support/profile_folder"
require "tmpdir"

describe Lyre::Config do
  let(:fixtures) { File.expand_path("../fixtures/config", __dir__) }
  let(:profile) { ProfileFolder.new }

  after { profile.remove }

  def fixture(name)
    Lyre::Profile.new(File.join(fixtures, name, "example"))
  end

  def load_fixture(name, env: {})
    Lyre::Config.load(fixture(name), env:)
  end

  def assert_calendar_server(config, headers:, timeout:, max_result:)
    calendar = config.servers.find { |server| server.name == "calendar" }

    assert_equal(
      ["https://calendar.example/mcp", headers, ["event*"], ["delete_*"], timeout, max_result],
      [calendar.url, calendar.headers, calendar.allow, calendar.ask, calendar.timeout, calendar.max_result]
    )
  end

  def assert_mail_server(config, timeout:, max_result:)
    mail = config.servers.find { |server| server.name == "mail" }

    assert_equal(
      ["http://localhost:3000/mcp", {}, [], [], timeout, max_result],
      [mail.url, mail.headers, mail.allow, mail.ask, mail.timeout, mail.max_result]
    )
  end

  def fingerprint_with(settings = {"model" => "mock/model"})
    profile.write_settings(settings)
    Lyre::Config.read(Lyre::Profile.new(profile.path)).fingerprint
  end

  def check_profile = Lyre::Config.check(Lyre::Profile.new(profile.path))

  def holds_a_secret(path, key)
    "#{path}: \"mcp.servers.calendar.#{key}\" holds a secret; name an environment variable in \"auth\" instead"
  end

  def multiple_problems_messages
    shared = "_shared/settings.json"
    profile = "example/.riffer/settings.json"
    [
      holds_a_secret(shared, "url"),
      holds_a_secret(profile, "headers.Cookie"),
      "#{profile}: \"model\" must be a string of the form \"provider/name\""
    ]
  end

  def profile_with_providers(server: {})
    keyed = {"url" => "https://a.example/v1", "key" => %w[FIRST_KEY SECOND_KEY], "options" => {"top_k" => 20}}
    profile.write_settings(
      "model" => "keyed/a",
      "providers" => {"keyed" => keyed, "open" => {"url" => "https://b.example/v1"}},
      "mcp" => {"servers" => {"mail" => {"url" => "https://mail.example", **server}}}
    )
    Lyre::Profile.new(profile.path)
  end

  def profile_with_oauth(oauth)
    server = {"url" => "https://calendar.example/mcp", "oauth" => oauth}
    profile.write_settings("model" => "mock/model", "mcp" => {"servers" => {"calendar" => server}})
    Lyre::Profile.new(profile.path)
  end

  def server_with_key = {"auth" => {"key" => ["MAIL_KEY"]}, "headers" => {"Authorization" => "${key}"}}

  describe ".load" do
    it "raises Invalid when the profile file is missing" do
      assert_raises_with_message(Lyre::Invalid, "example/.riffer/settings.json: file is missing") do
        load_fixture("missing_profile")
      end
    end

    it "raises Invalid when the profile file has invalid JSON" do
      assert_raises_with_message(Lyre::Invalid, "example/.riffer/settings.json: invalid JSON") do
        load_fixture("invalid_json")
      end
    end

    it "raises Invalid when the profile file is not a JSON object" do
      assert_raises_with_message(Lyre::Invalid, "example/.riffer/settings.json: must be a JSON object") do
        load_fixture("not_an_object")
      end
    end

    it "raises Invalid when the shared file is not a JSON object" do
      assert_raises_with_message(Lyre::Invalid, "_shared/settings.json: must be a JSON object") do
        load_fixture("shared_not_object")
      end
    end

    it "raises Invalid listing every secret problem" do
      assert_raises_with_message(
        Lyre::Invalid,
        <<~MESSAGE
          example/.riffer/settings.json: "mcp.servers.calendar.url" holds a secret; name an environment variable in "auth" instead
          example/.riffer/settings.json: "mcp.servers.calendar.headers.Cookie" holds a secret; name an environment variable in "auth" instead
        MESSAGE
          .chomp
      ) do
        load_fixture("secret_problem")
      end
    end

    it "raises Invalid listing every schema problem" do
      assert_raises_with_message(
        Lyre::Invalid,
        <<~MESSAGE
          example/.riffer/settings.json: "reasoning" must be one of "off", "low", "medium", "high", "xhigh", "max"
          example/.riffer/settings.json: unknown key "mcp.servers.calendar.timout"
        MESSAGE
          .chomp
      ) do
        load_fixture("schema_problem")
      end
    end

    it "raises Invalid listing problems from both files, secrets before schema" do
      assert_raises_with_message(Lyre::Invalid, multiple_problems_messages.join("\n")) do
        load_fixture("multiple_problems")
      end
    end

    it "raises Invalid when the file of a variable can't be read" do
      assert_raises_with_message(Lyre::Invalid, "MAIL_KEY_FILE: file is missing") do
        Lyre::Config.load(profile_with_providers(server: server_with_key), env: {"MAIL_KEY_FILE" => "/no/such/file"})
      end
    end

    it "raises Invalid when environment variables are missing" do
      assert_raises_with_message(
        Lyre::Invalid,
        "server \"calendar\" is missing environment variables: CALENDAR_KEY, ORG_ID"
      ) do
        load_fixture("missing_variables")
      end
    end

    it "raises Invalid when the secret of a client is missing" do
      assert_raises_with_message(
        Lyre::Invalid,
        "server \"calendar\" is missing environment variables: CALENDAR_CLIENT"
      ) do
        Lyre::Config.load(profile_with_oauth("client_id" => "lyre", "client_secret" => ["CALENDAR_CLIENT"]), env: {})
      end
    end

    it "raises Invalid naming the missing variables of servers and providers together" do
      assert_raises_with_message(
        Lyre::Invalid,
        "server \"mail\" is missing environment variables: MAIL_KEY\n" \
          "provider \"keyed\" is missing environment variables: FIRST_KEY or SECOND_KEY"
      ) do
        Lyre::Config.load(profile_with_providers(server: server_with_key), env: {})
      end
    end

    it "loads the providers with their keys and options" do
      providers = Lyre::Config.load(profile_with_providers, env: {"SECOND_KEY" => "hunter2"}).providers

      assert_equal(
        [["keyed", "https://a.example/v1", "hunter2", {"top_k" => 20}], ["open", "https://b.example/v1", nil, {}]],
        providers.map { |provider| [provider.name, provider.url, provider.key, provider.options] }
      )
    end

    it "takes the keys of servers, listed providers and known providers from files" do
      profile.write("key", "hunter2\n")
      names = %w[MAIL_KEY FIRST_KEY ANTHROPIC_API_KEY]
      env = names.to_h { |name| ["#{name}_FILE", File.join(profile.path, "key")] }
      config = Lyre::Config.load(profile_with_providers(server: server_with_key), env:)

      assert_equal(
        [{"Authorization" => "hunter2"}, "hunter2", ["hunter2"] * 3],
        [config.servers.first.headers, config.providers.first.key, config.env.values_at(*names)]
      )
    end

    it "loads the model from the profile file" do
      assert_equal(
        "anthropic/claude-sonnet-4-5",
        load_fixture("valid", env: {"CALENDAR_KEY" => "s"}).model("chat").name
      )
    end

    it "takes the model for one that sees no images unless the settings say so" do
      seen = [{}, {"images" => false}, {"images" => true}].map do |images|
        profile.write_settings("model" => "mock/model", **images)
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).images?
      end

      assert_equal([false, false, true], seen)
    end

    it "loads the reasoning from the shared file" do
      assert_equal("high", load_fixture("valid", env: {"CALENDAR_KEY" => "s"}).model("chat").reasoning)
    end

    it "uses what a role names and the chat's value for the rest" do
      roles = [{"model" => "mock/big"}, {"reasoning" => "high"}, {}].map do |review|
        profile.write_settings("model" => "mock/model", "reasoning" => "low", "models" => {"review" => review})
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).model("review")
      end

      assert_equal(
        [["mock/big", "low"], ["mock/model", "high"], ["mock/model", "low"]],
        roles.map { |model| [model.name, model.reasoning] }
      )
    end

    it "gives every role the chat's model when the settings name none" do
      profile.write_settings("model" => "mock/model")
      models = Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).models

      assert_equal(
        [["chat", "mock/model", nil], ["review", "mock/model", nil]],
        models.map { |model| [model.role, model.name, model.reasoning] }
      )
    end

    it "has no speech without the role" do
      profile.write_settings("model" => "mock/model")

      assert_nil(Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).speech)
    end

    it "gives speech the url and key of its provider, and waits 120 seconds unless told otherwise" do
      providers = {"local" => {"url" => "https://a.example/v1", "key" => ["SPEECH_KEY"]}}
      speeches = [{}, {"timeout" => 7}].map do |own|
        speech = {"model" => "local/org/whisper", **own}
        profile.write_settings("model" => "mock/model", "providers" => providers, "models" => {"speech" => speech})
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {"SPEECH_KEY" => "hunter2"}).speech
      end

      assert_equal(
        [120, 7].map { |timeout| ["https://a.example/v1", "hunter2", "org/whisper", timeout] },
        speeches.map { |speech| [speech.url, speech.key, speech.model, speech.timeout] }
      )
    end

    it "has no sandbox without an address, or without the tool that uses it" do
      settings = {"model" => "mock/model", "sandbox" => {"address" => "sandbox:4000"}}
      sandboxes = [
        {"model" => "mock/model"},
        {**settings, "extensions" => {"disabled" => ["ruby_eval"]}},
        settings
      ].map do |written|
        profile.write_settings(written)
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).sandbox
      end

      assert_equal([nil, nil, Lyre::Sandbox], [*sandboxes.first(2), sandboxes.last.class])
    end

    it "refuses a time zone that the machine doesn't have" do
      profile.write_settings("model" => "mock/model", "timezone" => "Mars/Olympus")

      assert_raises_with_message(Lyre::Invalid, Lyre::TimeZone.problems(["Mars/Olympus"]).fetch(0)) do
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {})
      end
    end

    it "loads the step limit" do
      assert_equal(20, load_fixture("no_shared").max_steps)
    end

    it "limits a turn to 50 steps when the settings name no limit" do
      assert_equal(50, load_fixture("valid", env: {"CALENDAR_KEY" => "s"}).max_steps)
    end

    it "has reminders unless their setting is off or their extension disabled" do
      settings = [{}, {"schedule" => {"chat_jobs" => false}}, {"extensions" => {"disabled" => ["reminders"]}}]
      results = settings.map do |some|
        profile.write_settings("model" => "mock/model", **some)
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).chat_jobs?
      end

      assert_equal([true, false, false], results)
    end

    it "offers check-ins unless that or reminders are off" do
      results = [{}, {"offers" => false}, {"chat_jobs" => false}].map do |schedule|
        profile.write_settings("model" => "mock/model", "schedule" => schedule)
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).check_in_offers?
      end

      assert_equal([true, false, false], results)
    end

    it "loads when an episode ends and what the next one carries over" do
      settings = {
        "model" => "mock/model",
        "episodes" => {"idle_hours" => 0.5, "carry_messages" => 0, "max_tokens" => 9}
      }
      profile.write_settings(settings)
      episodes = Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).episodes

      assert_equal([0.5, 0, 9], [episodes.idle_hours, episodes.carry_messages, episodes.max_tokens])
    end

    it "waits for an approval as long as the settings say, and 30 minutes when they don't" do
      seconds = [{"approvals" => {"timeout" => 90}}, {}].map do |settings|
        profile.write_settings("model" => "mock/model", **settings)
        Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).approval_seconds
      end

      assert_equal([90, 1800], seconds)
    end

    it "ends an episode after 4 hours and carries 6 messages over when the settings name neither" do
      episodes = load_fixture("no_shared").episodes

      assert_equal([4, 6, 24_000], [episodes.idle_hours, episodes.carry_messages, episodes.max_tokens])
    end

    it "builds the calendar server with resolved headers and tool rules" do
      config = load_fixture("valid", env: {"CALENDAR_KEY" => "secret123"})

      assert_calendar_server(
        config,
        headers: {"Authorization" => "Bearer secret123", "Accept" => "application/json"},
        timeout: 60,
        max_result: 10_000
      )
    end

    it "builds the mail server from the shared file with its timeout" do
      config = load_fixture("valid", env: {"CALENDAR_KEY" => "secret123"})

      assert_mail_server(config, timeout: 30, max_result: 16_000)
    end

    it "fills in the placeholders of a url and lists the secrets" do
      config = load_fixture("url_placeholders", env: {"NOTES_TEAM" => "red", "NOTES_KEY" => "a b"})

      assert_equal(
        [["https://notes.example/red/mcp?api_key=a%20b", ["red", "a b"]]],
        config.servers.map { |server| [server.url, server.secrets] }
      )
    end

    it "takes the client of a server that needs a sign-in from the settings, and its secret from the environment" do
      env = {"CALENDAR_CLIENT" => "hunter2"}
      servers = Lyre::Config
        .load(
          profile_with_oauth("client_id" => "lyre", "client_secret" => env.keys, "scopes" => ["read"]),
          env:
        )
        .servers

      assert_equal(
        [Lyre::Config::OAuth.new(client_id: "lyre", client_secret: "hunter2", scopes: ["read"]), ["hunter2"]],
        [servers.first.oauth, servers.first.secrets]
      )
    end

    it "needs no client for a server where clients register themselves" do
      server = Lyre::Config.load(profile_with_oauth({}), env: {}).servers.first

      assert_equal(
        [Lyre::Config::OAuth.new(client_id: nil, client_secret: nil, scopes: []), []],
        [server.oauth, server.secrets]
      )
    end

    it "works without a shared file" do
      config = load_fixture("no_shared")

      model = config.model("chat")

      assert_equal(["anthropic/claude-sonnet-4-5", "low", 1], [model.name, model.reasoning, config.servers.size])
    end

    it "loads the extensions that are not disabled" do
      extensions = load_fixture("valid", env: {"CALENDAR_KEY" => "s"}).extensions.keys

      assert_equal(%w[persona learned_skills mcp memory note reminders recall ruby_eval send_file forget], extensions)
    end

    it "computes a fingerprint as a SHA-256 hex digest" do
      assert_match(/\A[0-9a-f]{64}\z/, load_fixture("valid", env: {"CALENDAR_KEY" => "s"}).fingerprint)
    end

    it "does not change the fingerprint when a secret changes" do
      config1 = load_fixture("valid", env: {"CALENDAR_KEY" => "secret1"})
      config2 = load_fixture("valid", env: {"CALENDAR_KEY" => "secret2"})

      assert_equal(config1.fingerprint, config2.fingerprint)
    end
  end

  describe ".read" do
    it "raises Invalid when the profile has problems" do
      assert_raises_with_message(Lyre::Invalid, multiple_problems_messages.join("\n")) do
        Lyre::Config.read(fixture("multiple_problems"))
      end
    end

    it "returns the fingerprint that a loaded profile has, without needing its variables" do
      loaded = load_fixture("valid", env: {"CALENDAR_KEY" => "secret123"})

      assert_equal(loaded.fingerprint, Lyre::Config.read(fixture("valid")).fingerprint)
    end

    it "keeps header values as written in the merged settings" do
      settings = Lyre::Config.read(fixture("valid")).settings

      assert_equal("Bearer ${key}", settings.dig("mcp", "servers", "calendar", "headers", "Authorization"))
    end

    it "attributes each value to the file it came from" do
      sources = Lyre::Config.read(fixture("valid")).sources

      assert_equal(
        {
          "model" => "example/.riffer/settings.json",
          "reasoning" => "_shared/settings.json",
          "mcp.servers.calendar.url" => "example/.riffer/settings.json",
          "mcp.servers.mail.timeout" => "_shared/settings.json"
        },
        sources.slice("model", "reasoning", "mcp.servers.calendar.url", "mcp.servers.mail.timeout")
      )
    end

    it "computes the same fingerprint for settings in another order" do
      settings = {"model" => "mock/model", "extensions" => {"disabled" => ["mcp"]}}

      assert_equal(fingerprint_with(settings), fingerprint_with(settings.to_a.reverse.to_h))
    end

    it "keeps the fingerprint of a profile without extensions, because owners compare it across versions" do
      assert_equal(
        "7706d4cfd92d45a65245a6be8f1887fd204bdf7b192ef5bde2a57752c3921fd6",
        fingerprint_with({"model" => "mock/model", "extensions" => {"disabled" => %w[mcp persona skills]}})
      )
    end

    it "changes the fingerprint with a setting" do
      refute_equal(fingerprint_with({"model" => "mock/model"}), fingerprint_with({"model" => "mock/other"}))
    end

    it "changes the fingerprint with AGENTS.md" do
      before = fingerprint_with
      profile.write("AGENTS.md", "Be terse.")

      refute_equal(before, fingerprint_with)
    end

    it "changes the fingerprint with schedule.yml" do
      settings = {"model" => "mock/model", "channels" => {"matrix" => MatrixSettings::WRITTEN}}
      profile.write("schedule.yml", ProfileFolder::JOB)
      before = fingerprint_with(settings)
      profile.write("schedule.yml", ProfileFolder::JOB.sub("prompt: ", "prompt: Now "))

      refute_equal(before, fingerprint_with(settings))
    end

    it "changes the fingerprint with the text of a skill" do
      profile.write_skill("greet", body: "Say hello.")
      before = fingerprint_with
      profile.write_skill("greet", body: "Say goodbye.")

      refute_equal(before, fingerprint_with)
    end

    it "changes the fingerprint with the name of a skill" do
      profile.write_skill("greet")
      before = fingerprint_with
      profile.delete("skills/greet/SKILL.md")
      profile.write_skill("welcome")

      refute_equal(before, fingerprint_with)
    end
  end

  describe ".check" do
    it "returns the problem when the profile file is missing" do
      assert_equal(
        ["example/.riffer/settings.json: file is missing"],
        Lyre::Config.check(fixture("missing_profile")).problems
      )
    end

    it "returns the problem when the JSON is invalid" do
      assert_equal(
        ["example/.riffer/settings.json: invalid JSON"],
        Lyre::Config.check(fixture("invalid_json")).problems
      )
    end

    it "returns the problem when the file is not UTF-8" do
      Dir.mktmpdir do |dir|
        settings = File.join(dir, "example", ".riffer", "settings.json")
        FileUtils.mkdir_p(File.dirname(settings))
        File.binwrite(settings, "{\"model\": \"a/\xFF\"}")

        assert_equal(
          ["example/.riffer/settings.json: is not UTF-8 text"],
          Lyre::Config.check(Lyre::Profile.new(File.join(dir, "example"))).problems
        )
      end
    end

    it "names a non-ASCII profile and key when the path is not marked as UTF-8" do
      Dir.mktmpdir do |dir|
        settings = File.join(dir, "é", ".riffer", "settings.json")
        FileUtils.mkdir_p(File.dirname(settings))
        File.write(settings, "{\"model\": \"mock/model\", \"clé\": 1}")

        assert_equal(
          ["é/.riffer/settings.json: unknown key \"clé\""],
          Lyre::Config.check(Lyre::Profile.new(File.join(dir, "é").b)).problems
        )
      end
    end

    it "returns the problem when the JSON is not an object" do
      assert_equal(
        ["example/.riffer/settings.json: must be a JSON object"],
        Lyre::Config.check(fixture("not_an_object")).problems
      )
    end

    it "returns the problem when the shared file is not an object" do
      assert_equal(
        ["_shared/settings.json: must be a JSON object"],
        Lyre::Config.check(fixture("shared_not_object")).problems
      )
    end

    {".riffer" => "example/.riffer", "../_shared" => "_shared"}.each do |folder, label|
      it "returns the problem when #{label}/settings.json is a folder" do
        profile.write_settings("model" => "mock/model")
        FileUtils.rm_f(File.join(profile.path, folder, "settings.json"))
        FileUtils.mkdir_p(File.join(profile.path, folder, "settings.json"))

        assert_equal(
          "#{label}/settings.json: cannot be read: Is a directory",
          Lyre::Config.check(Lyre::Profile.new(profile.path)).problems.first
        )
      end
    end

    it "returns secret and schema problems together" do
      assert_equal(multiple_problems_messages, Lyre::Config.check(fixture("multiple_problems")).problems)
    end

    it "reads the shared file next to the profile when the path ends in a dot" do
      assert_equal(
        multiple_problems_messages,
        Lyre::Config.check(Lyre::Profile.new(File.join(fixtures, "multiple_problems", "example", "."))).problems
      )
    end

    it "returns the problem when AGENTS.md is missing" do
      profile.write_settings("model" => "mock/model")
      profile.delete("AGENTS.md")

      assert_equal(["example/AGENTS.md: file is missing"], check_profile.problems)
    end

    it "returns no variables when there are problems" do
      assert_empty(Lyre::Config.check(fixture("multiple_problems")).variables)
    end

    it "returns no problems for a valid profile" do
      assert_empty(Lyre::Config.check(fixture("valid")).problems)
    end

    it "returns the referenced variables for a valid profile" do
      assert_equal(["CALENDAR_KEY"], Lyre::Config.check(fixture("valid")).variables)
    end

    it "returns the variables of servers and providers" do
      assert_equal(
        %w[MAIL_KEY FIRST_KEY SECOND_KEY],
        Lyre::Config.check(profile_with_providers(server: server_with_key)).variables
      )
    end

    it "returns the variables that hold the secret of a client" do
      settings = {"client_id" => "lyre", "client_secret" => ["CALENDAR_CLIENT"]}

      assert_equal(["CALENDAR_CLIENT"], Lyre::Config.check(profile_with_oauth(settings)).variables)
    end

    it "returns the variables a url uses" do
      assert_equal(%w[NOTES_TEAM NOTES_KEY], Lyre::Config.check(fixture("url_placeholders")).variables)
    end

    it "returns no variables when nothing uses placeholders" do
      assert_empty(Lyre::Config.check(fixture("no_shared")).variables)
    end

    it "returns the referenced variables even when they are unset" do
      assert_equal(%w[CALENDAR_KEY ORG_ID], Lyre::Config.check(fixture("missing_variables")).variables)
    end

    it "accepts a missing AGENTS.md when the persona extension is disabled" do
      profile.write_settings("model" => "mock/model", "extensions" => {"disabled" => ["persona"]})
      profile.delete("AGENTS.md")

      assert_empty(check_profile.problems)
    end

    it "accepts a broken skill when the skills extension is disabled" do
      profile.write_settings("model" => "mock/model", "extensions" => {"disabled" => ["skills"]})
      profile.write_skill("weekly", name: "weekly-plan")

      assert_empty(check_profile.problems)
    end

    it "returns no notes for a valid profile" do
      assert_empty(Lyre::Config.check(fixture("valid")).notes)
    end

    it "returns a note when a server's auth lists the key of a provider in the profile" do
      assert_equal(
        ["\"auth\" of server \"mail\" lists SECOND_KEY, so the server can get the key of a model provider"],
        Lyre::Config.check(profile_with_providers(server: {"auth" => {"key" => ["SECOND_KEY"]}})).notes
      )
    end

    it "returns a note for each model provider's key that a server's auth lists" do
      profile.write_settings(
        "model" => "mock/model",
        "mcp" => {
          "servers" => {
            "calendar" => {
              "url" => "https://calendar.example/mcp",
              "auth" => {"key" => %w[CALENDAR_KEY ANTHROPIC_API_KEY], "other" => ["OPENROUTER_API_KEY"]}
            }
          }
        }
      )

      assert_equal(
        %w[ANTHROPIC_API_KEY OPENROUTER_API_KEY].map { |key|
          "\"auth\" of server \"calendar\" lists #{key}, so the server can get the key of a model provider"
        },
        check_profile.notes
      )
    end

    it "returns the variables that hold the key of a channel's store" do
      profile.write_settings("model" => "mock/model", "channels" => {"matrix" => MatrixSettings::WRITTEN})

      assert_equal(["LYRE_MATRIX_KEY"], check_profile.variables)
    end

    it "returns a note for each channel that nobody may write on" do
      notes = [
        MatrixSettings::WRITTEN.except("allowed"),
        MatrixSettings::WRITTEN.merge("allowed" => []),
        MatrixSettings::WRITTEN
      ].map do |channel|
        profile.write_settings("model" => "mock/model", "channels" => {"matrix" => channel})
        check_profile.notes
      end

      note = "\"channels.matrix.allowed\" lists nobody, so Lyre answers nobody there"

      assert_equal([[note], [note], []], notes)
    end
  end

  describe "#skill_learning" do
    def skill_learning(settings)
      profile.write_settings({"model" => "mock/model", **settings})
      Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).skill_learning
    end

    it "is off without the extension" do
      settings = {"learning" => {"skills" => "auto"}, "extensions" => {"disabled" => ["learned_skills"]}}

      assert_equal("off", skill_learning(settings))
    end

    it "asks unless told otherwise" do
      assert_equal(
        %w[ask auto],
        [{}, {"learning" => {"skills" => "auto"}}].map { |settings| skill_learning(settings) }
      )
    end
  end

  describe "#profile_skills" do
    def profile_skills(disabled)
      profile.write_settings({"model" => "mock/model", "extensions" => {"disabled" => disabled}})
      profile.write_skill("plan")
      Lyre::Config.load(Lyre::Profile.new(profile.path), env: {}).profile_skills
    end

    it "has none when they are disabled" do
      assert_empty(profile_skills(["skills"]))
    end

    it "names them" do
      assert_equal(["plan"], profile_skills([]))
    end
  end

  describe ".backup_key" do
    def problem(...)
      Lyre::Config.backup_key(...)
      nil
    rescue Lyre::Invalid => e
      e.problems.first
    end

    let(:settings) { {"backup" => {"key" => %w[NEW_KEY OLD_KEY]}} }

    it "refuses settings without a key for backups" do
      assert_equal("\"backup.key\" is not set, and a backup is always encrypted", problem({}, {}))
    end

    it "refuses a variable that names a missing file" do
      assert_match(/NEW_KEY_FILE/, problem(settings, {"NEW_KEY_FILE" => "/no/such/file"}))
    end

    it "refuses when no variable is set" do
      assert_equal("setting \"backup\" is missing environment variables: NEW_KEY or OLD_KEY", problem(settings, {}))
    end

    it "takes the first variable that is set" do
      assert_equal("hunter2", Lyre::Config.backup_key(settings, {"OLD_KEY" => "hunter2"}))
    end
  end
end
