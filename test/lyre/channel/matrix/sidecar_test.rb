# frozen_string_literal: true

require "test_helper"
require "support/matrix_settings"
require "tmpdir"

describe Lyre::Channel::Matrix::Sidecar do
  let(:folder) { Dir.mktmpdir }

  after { FileUtils.remove_entry(folder) }

  def program(script)
    path = File.join(folder, "program")
    File.write(path, "#!/bin/sh\n#{script}\n")
    File.chmod(0o700, path)
    path
  end

  def start(script, env: {})
    Lyre::Channel::Matrix::Sidecar.start(
      "serve",
      MatrixSettings.channel,
      folder:,
      env: {"PATH" => ENV.fetch("PATH"), "LYRE_MATRIX_KEY" => "store key"}.merge(env),
      program: program(script)
    )
  end

  def events_of(script, **)
    sidecar = start(script, **)
    events = []
    sidecar.each_event { |event| events << event }
    sidecar.close
    events
  end

  describe ".start" do
    it "refuses to start without the key of the store" do
      assert_raises_with_message(
        Lyre::Invalid,
        "channel \"matrix\" is missing environment variables: LYRE_MATRIX_KEY"
      ) { start("true", env: {"LYRE_MATRIX_KEY" => ""}) }
    end

    it "says when the program is not installed" do
      assert_raises_with_message(Lyre::Invalid, "channel matrix: the program /missing/program is not on PATH") do
        Lyre::Channel::Matrix::Sidecar.start(
          "serve",
          MatrixSettings.channel,
          folder:,
          env: {"LYRE_MATRIX_KEY" => "store key"},
          program: "/missing/program"
        )
      end
    end

    it "writes the settings as the first line" do
      assert_equal(
        [
          {
            "mode" => "serve",
            "folder" => folder,
            "homeserver" => "https://matrix.example.org",
            "user" => "@lyre:example.org",
            "allowed" => ["@owner:example.org"],
            "store_key" => "store key",
            "position" => nil
          }
        ],
        events_of("head -n 1")
      )
    end

    it "gives the program no other secret of the environment" do
      script = "read -r line; echo \"{\\\"names\\\": \\\"$(env | cut -d= -f1 | tr '\\n' ' ')\\\"}\""
      names = events_of(script, env: {"MODEL_KEY" => "secret", "NO_PROXY" => "localhost"}).fetch(0).fetch("names")

      assert_equal([[], %w[NO_PROXY]], [names.split & %w[MODEL_KEY LYRE_MATRIX_KEY], names.split & %w[NO_PROXY]])
    end

    it "runs the program in a process group of its own, because Ctrl-C reaches the whole group of Lyre" do
      group = events_of("read -r line; echo \"{\\\"group\\\": $(ps -o pgid= -p $$)}\"").fetch(0).fetch("group")

      refute_equal(Process.getpgrp, group)
    end

    it "keeps the files that the program writes to its own user" do
      events_of("read -r line; touch \"#{folder}/keys\"")

      assert_equal(0o600, File.stat(File.join(folder, "keys")).mode & 0o777)
    end
  end

  describe "#write" do
    it "does nothing once the program has ended" do
      sidecar = start("exec 0<&-")
      sidecar.each_event { nil }

      assert_nil(sidecar.write({"command" => "stop"}))
      sidecar.close
    end
  end

  describe "#close" do
    it "ends a program that does not end by itself" do
      sidecar = start("exec sleep 60")
      status = sidecar.close(seconds: 0.1)

      assert_equal(Signal.list.fetch("KILL"), status.termsig)
    end
  end
end
