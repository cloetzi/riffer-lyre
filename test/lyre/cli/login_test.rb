# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/fake_sidecar"
require "support/matrix_settings"
require "support/profile_folder"
require "tmpdir"

describe Lyre::CLI::Login do
  let(:profile) { ProfileFolder.new }
  let(:state_dir) { Dir.mktmpdir }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  before { write_settings("matrix" => MatrixSettings::WRITTEN) }

  after do
    profile.remove
    FileUtils.remove_entry(state_dir)
  end

  def write_settings(channels)
    profile.write_settings("model" => "mock/model", "channels" => channels)
  end

  def login(*events, input: StringIO.new, env: {})
    @sidecar = FakeSidecar.new(*events).tap(&:finish)
    start_sidecar = lambda do |mode, settings, folder, env|
      @started = [mode, settings.user, folder]
      @env = env
      @sidecar
    end

    Lyre::CLI::Login.call(Lyre::Profile.new(profile.path), state_dir, start_sidecar:, input:, out:, err:, env:)
  end

  describe ".call" do
    it "refuses a profile without channels" do
      write_settings({})

      assert_equal(
        [1, "no channel is set under \"channels\", so there is nothing to sign in to\n"],
        [login, err.string]
      )
    end

    it "returns 130 on Ctrl-C and ends the program" do
      out.define_singleton_method(:puts) { |*_lines| raise Interrupt }
      status = login({"event" => "signed_in", "user" => "@lyre:example.org"})

      assert_equal([130, true], [status, @sidecar.closed?])
    end

    it "prints why it failed and returns 1" do
      status = login({"event" => "failed", "problem" => "wrong password"})

      assert_equal([1, "channel matrix: wrong password\n"], [status, err.string])
    end

    it "returns 1 when the program ends too early" do
      assert_equal([1, "channel matrix: the Matrix program ended by itself\n"], [login, err.string])
    end

    it "starts the program for a login in the channel's folder" do
      status = login({"event" => "done"})
      folder = File.join(File.realpath(state_dir), "runtime/matrix")

      assert_equal([0, ["login", "@lyre:example.org", folder]], [status, @started])
    end

    it "gives the program the variables that files hold" do
      path = File.join(state_dir, "matrix_key")
      File.write(path, "hunter2")
      login({"event" => "done"}, env: {"LYRE_MATRIX_KEY_FILE" => path})

      assert_equal("hunter2", @env.fetch("LYRE_MATRIX_KEY"))
    end

    it "passes on a password from a pipe" do
      login({"event" => "password_needed"}, {"event" => "done"}, input: StringIO.new("sesame\n"))

      assert_equal({"command" => "password", "password" => "sesame"}, @sidecar.written.pop)
    end

    it "does not show a password that is typed" do
      input = StringIO.new("sesame\n")
      input.define_singleton_method(:tty?) { true }
      input.define_singleton_method(:noecho) { |&read| "#{read.call(self).chomp} unseen\n" }
      login({"event" => "password_needed"}, {"event" => "done"}, input:)

      assert_equal("sesame unseen", @sidecar.written.pop.fetch("password"))
    end

    {"y\n" => true, "\n" => false}.each do |answer, wanted|
      it "explains a new identity, and takes #{answer.inspect} as #{wanted ? "yes" : "no"}" do
        lost = {"event" => "identity_lost", "user" => "@lyre:example.org"}
        login(lost, {"event" => "done"}, input: StringIO.new(answer))

        assert_equal(
          [{"command" => "new_identity", "wanted" => wanted}, true],
          [@sidecar.written.pop, out.string.include?("will warn you that the identity of @lyre:example.org changed")]
        )
      end
    end

    {"y\n" => true, "yes\n" => true, "n\n" => false, "\n" => false, "" => false}.each do |answer, same|
      it "takes #{answer.inspect} as #{same ? "the same" : "different"} emoji" do
        emoji = [{"symbol" => "🐶", "name" => "Dog"}, {"symbol" => "🔑", "name" => "Key"}]
        compare = {"event" => "compare", "user" => "@owner:example.org", "emoji" => emoji}
        login(compare, {"event" => "done"}, input: StringIO.new(answer))

        assert_equal(
          [{"command" => "compared", "same" => same}, true],
          [@sidecar.written.pop, out.string.include?("🐶 Dog  🔑 Key")]
        )
      end
    end

    it "tells how far it is" do
      login(
        {"event" => "signed_in", "user" => "@lyre:example.org"},
        {"event" => "note", "text" => "the homeserver answers again"},
        {"event" => "verification_needed", "user" => "@owner:example.org"},
        {"event" => "verification_failed", "user" => "@owner:example.org", "problem" => "cancelled"},
        {"event" => "verified", "user" => "@owner:example.org"},
        {"event" => "done"}
      )

      assert_equal(
        <<~TEXT,
          Signed in as @lyre:example.org.
          the homeserver answers again
          In your chat app, as @owner:example.org: start an encrypted chat with @lyre:example.org,
          open its profile there and choose to verify it by emoji. Waiting for that.
          That did not work: cancelled. Start the verification again in the app.
          @owner:example.org is verified.
        TEXT
        out.string
      )
    end
  end
end
