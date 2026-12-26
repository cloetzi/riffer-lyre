# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::Config::SecretFiles do
  let(:folder) { Dir.mktmpdir }

  after { FileUtils.remove_entry(folder) }

  def secret_file(content, name: "secret")
    path = File.join(folder, name)
    File.write(path, content)
    path
  end

  def fill(env, names: ["CALENDAR_KEY"])
    Lyre::Config::SecretFiles.fill(names, env)
  end

  def assert_problem(problem, env)
    assert_equal([env, [problem]], fill(env))
  end

  describe ".source" do
    it "is nil when neither the variable nor its file is set" do
      assert_nil(Lyre::Config::SecretFiles.source("CALENDAR_KEY", {"CALENDAR_KEY" => " ", "CALENDAR_KEY_FILE" => ""}))
    end

    it "names the variable that is set" do
      assert_equal("CALENDAR_KEY", Lyre::Config::SecretFiles.source("CALENDAR_KEY", {"CALENDAR_KEY" => "hunter2"}))
    end

    it "names the variable that names a file, also when the file does not exist" do
      env = {"CALENDAR_KEY_FILE" => "/no/such/file"}

      assert_equal("CALENDAR_KEY_FILE", Lyre::Config::SecretFiles.source("CALENDAR_KEY", env))
    end
  end

  describe ".fill" do
    it "leaves a variable alone when no file is named for it" do
      env = {"CALENDAR_KEY" => "hunter2", "CALENDAR_KEY_FILE" => " "}

      assert_equal([env, []], fill(env))
    end

    it "leaves a variable alone that is not one of the names" do
      env = {"SSL_CERT_FILE" => "/no/such/file"}

      assert_equal([env, []], fill(env))
    end

    it "reports a variable that is set together with its file" do
      assert_problem(
        "CALENDAR_KEY and CALENDAR_KEY_FILE are both set; unset one of them",
        {"CALENDAR_KEY" => "hunter2", "CALENDAR_KEY_FILE" => secret_file("hunter2")}
      )
    end

    it "reports a missing file without its path, which could be the secret itself" do
      assert_problem("CALENDAR_KEY_FILE: file is missing", {"CALENDAR_KEY_FILE" => "hunter2"})
    end

    it "reports an empty file" do
      assert_problem("CALENDAR_KEY_FILE: file is empty", {"CALENDAR_KEY_FILE" => secret_file("\n")})
    end

    it "reads a file without the line break at its end" do
      path = secret_file(" hunter2 \n")

      assert_equal(
        [{"CALENDAR_KEY" => " hunter2 ", "CALENDAR_KEY_FILE" => path}, []],
        fill({"CALENDAR_KEY" => "", "CALENDAR_KEY_FILE" => path})
      )
    end

    it "fills what it can and reports every problem" do
      path = secret_file("hunter2")
      env = {"NOTES_KEY_FILE" => path, "MAIL_KEY_FILE" => "/no/such/file", "CALENDAR_KEY_FILE" => folder}

      assert_equal(
        [
          {**env, "NOTES_KEY" => "hunter2"},
          ["MAIL_KEY_FILE: file is missing", "CALENDAR_KEY_FILE: cannot be read: Is a directory"]
        ],
        fill(env, names: %w[NOTES_KEY MAIL_KEY CALENDAR_KEY])
      )
    end
  end
end
