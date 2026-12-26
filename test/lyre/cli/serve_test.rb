# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "support/fake_channel"
require "support/profile_folder"
require "support/recorded_output"
require "support/scripted_provider"
require "tmpdir"

describe Lyre::CLI::Serve do
  let(:profile) { ProfileFolder.new }
  let(:state_dir) { Dir.mktmpdir }
  let(:channel) { FakeChannel.new }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  before do
    ScriptedProvider.answer_with({content: "Hello."})
    write_settings("matrix" => {"allowed" => ["@owner"]})
  end

  after do
    ScriptedProvider.unregister
    profile.remove
    FileUtils.remove_entry(state_dir)
  end

  def write_settings(channels)
    profile.write_settings("model" => "scripted/model", "channels" => channels)
  end

  def call(channels: {"matrix" => channel}, dev: true)
    env = ScriptedProvider::ENVIRONMENT
    Lyre::CLI::Serve.call(Lyre::Profile.new(profile.path), state_dir, channels:, dev:, out:, err:, env:)
  end

  def serve(signal: "TERM")
    running = Thread.new { call }
    channel.wait_until_started
    yield
    Process.kill(signal, Process.pid)
    running.value
  end

  def answer_when_told_to_go_on(answer)
    begun = Queue.new
    go_on = Queue.new
    provider = Riffer::Providers::Mock.new(responses: [{content: answer}])
    provider.define_singleton_method(:execute_stream) do |params, events|
      begun << true
      go_on.pop
      super(params, events)
    end

    ScriptedProvider.register { provider }
    [begun, go_on]
  end

  describe ".call" do
    it "refuses a profile that Lyre can write to" do
      status = call(dev: false)

      assert_equal([1, "#{Lyre::Config::ReadOnly.problem(profile.path)}\n", []], [status, err.string, channel.events])
    end

    it "refuses a profile without channels" do
      write_settings({})

      assert_equal([1, "no channel is set under \"channels\", so nobody could write to Lyre\n"], [call, err.string])
    end

    it "refuses a channel that Lyre does not have" do
      status = call(channels: {})

      assert_equal([1, "channel \"matrix\" is not part of this version of Lyre\n"], [status, err.string])
    end

    it "prints why a channel can't connect and returns 1" do
      status = call(channels: {"matrix" => FakeChannel.new(problem: "matrix: no answer")})

      assert_equal([1, "matrix: no answer"], [status, err.string.lines(chomp: true).last])
    end

    it "returns 130 when Ctrl-C comes while it starts" do
      err.define_singleton_method(:puts) { |*_lines| raise Interrupt }

      assert_equal([130, []], [call, channel.events])
    end

    it "answers two rooms at once, each in its own conversation" do
      begun, go_on = answer_when_told_to_go_on("Hello.")
      rooms = []
      serve do
        %w[!home !work].each { |room| channel.say("Hello?", room:) }
        2.times { begun.pop(timeout: FakeChannel::WAIT_SECONDS) }
        2.times { go_on << true }
        rooms = channel.take(2).map(&:first).sort
      end

      sessions = Lyre::State::Sessions.new(File.join(state_dir, "runtime/sessions"))
      saved = %w[matrix:!home matrix:!work].map { |id| sessions.latest_episode(id)&.conversation }

      assert_equal([%w[!home !work], %w[matrix:!home matrix:!work]], [rooms, saved])
    end

    it "does not answer someone who is not allowed" do
      serve do
        channel.say("Let me in", sender: "@stranger")
        channel.say("Hello?")
        channel.take(1)
      end

      assert_equal([[], 1], [channel.rest, out.string.lines.size])
    end

    it "logs a turn with its profile and channel" do
      serve do
        channel.say("Hello?")
        channel.take(1)
      end

      line = JSON.parse(out.string)

      assert_equal(["example", "matrix", 1, "completed"], line.values_at("profile", "channel", "steps", "stop_reason"))
    end

    it "prints no text, sender or room of a message" do
      ScriptedProvider.answer_with({content: "The code is 1234."})
      serve do
        channel.say("What is the code?")
        channel.take(1)
      end

      refute_match(/code|1234|owner|home/, out.string + err.string)
    end

    it "logs a turn that failed" do
      ScriptedProvider.fail_after("", Riffer::Error.new("overloaded"))
      serve do
        channel.say("Hello?")
        channel.take(1)
      end

      assert_equal("failed", JSON.parse(out.string).fetch("stop_reason"))
    end

    %w[TERM INT].each do |signal|
      it "sends the answer of a running turn on #{signal} and returns 0" do
        begun, go_on = answer_when_told_to_go_on("Hello.")
        stopped = channel
        stopped.define_singleton_method(:stop) do
          super()
          go_on << true
        end

        status = serve(signal:) do
          channel.say("Hello?")
          begun.pop(timeout: FakeChannel::WAIT_SECONDS)
        end

        assert_equal([0, [["!home", "Hello."]], %i[start stop close]], [status, channel.rest, channel.events])
      end
    end

    it "puts back the previous signal handlers" do
      handler = -> (_signal) { }
      original = Signal.trap("TERM", handler)
      serve { nil }

      assert_same(handler, Signal.trap("TERM", original))
    end
  end
end
