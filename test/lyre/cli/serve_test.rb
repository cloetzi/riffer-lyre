# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "support/attachments"
require "support/fake_channel"
require "support/matrix_settings"
require "support/profile_folder"
require "support/recorded_output"
require "support/saved_episode"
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
    write_settings("matrix" => MatrixSettings::WRITTEN)
  end

  after do
    ScriptedProvider.unregister
    profile.remove
    FileUtils.remove_entry(state_dir)
  end

  def write_settings(channels)
    profile.write_settings("model" => "scripted/model", "images" => true, "channels" => channels)
  end

  def call(channel: self.channel(), dev: true, env: {})
    open_channel = lambda do |settings, folder, env, _log|
      @opened = [settings.user, folder]
      @env = env
      channel
    end

    env = ScriptedProvider::ENVIRONMENT.merge(env)
    Lyre::CLI::Serve.call(Lyre::Profile.new(profile.path), state_dir, open_channel:, dev:, out:, err:, env:)
  end

  def serve(signal: "TERM")
    running = Thread.new { call }
    channel.wait_until_started
    yield
    Process.kill(signal, Process.pid)
    running.value
  end

  def kill_when
    journal = File.join(state_dir, "runtime/journals/matrix.jsonl")
    process = fork do
      channel = FakeChannel.new
      yield(channel)
      Thread.new do
        channel.wait_until_started
        channel.say("Hello?", id: "$1")
      end

      call(channel:)
    end

    Process.wait(process)
    File.exist?(journal) ? File.readlines(journal).map { |line| JSON.parse(line).fetch("type") } : []
  end

  def sent_after_restart(count = 1)
    ScriptedProvider.answer_with({content: "Hello."})
    sent = []
    serve do
      channel.say("Hello?", id: "$1")
      channel.move_to("s1")
      yield(channel) if block_given?
      sent = channel.take(count)
    end

    sent + channel.rest
  end

  def answer_when_told_to_go_on(answer)
    begun = Queue.new
    go_on = Queue.new
    provider = Riffer::Providers::Mock.new(responses: [{content: answer}])
    provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
      begun << true
      go_on.pop
      super(params, events, **kwargs)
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

    it "prints why a channel can't connect and returns 1" do
      status = call(channel: FakeChannel.new(problem: "matrix: no answer"))

      assert_equal([1, "matrix: no answer"], [status, err.string.lines(chomp: true).last])
    end

    it "returns 130 when Ctrl-C comes while it starts" do
      err.define_singleton_method(:puts) { |*_lines| raise Interrupt }

      assert_equal([130, []], [call, channel.events])
    end

    it "opens a channel with its settings and its own folder in the state folder" do
      serve { nil }
      folder = File.join(File.realpath(state_dir), "runtime/matrix")

      assert_equal([["@lyre:example.org", folder], true], [@opened, Dir.exist?(folder)])
    end

    it "gives a channel the variables that files hold" do
      path = File.join(state_dir, "matrix_key")
      File.write(path, "hunter2")
      call(channel: FakeChannel.new(problem: "matrix: no answer"), env: {"LYRE_MATRIX_KEY_FILE" => path})

      assert_equal("hunter2", @env.fetch("LYRE_MATRIX_KEY"))
    end

    it "closes and returns 1 when a channel breaks down" do
      running = Thread.new { call }
      channel.wait_until_started
      channel.break_down("matrix: gone")

      assert_equal(
        [1, "matrix: gone", %i[start stop close]],
        [running.value, err.string.lines(chomp: true).last, channel.events]
      )
    end

    it "closes and returns 1 when an error ends a conversation" do
      ScriptedProvider.fail_after("", NotImplementedError.new("Hello?"))
      running = Thread.new { call }
      channel.wait_until_started
      channel.say("Hello?")

      assert_equal(
        [1, "conversation matrix:!home: ended by NotImplementedError"],
        [running.value, err.string.lines(chomp: true).last]
      )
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

      sessions = Lyre::State::Sessions.new(
        File.join(state_dir, "runtime/sessions"),
        Lyre::State::WriteLock.new(state_dir)
      )
      saved = %w[matrix:!home matrix:!work].map { |id| sessions.latest_episode(id)&.conversation }

      assert_equal([%w[!home !work], %w[matrix:!home matrix:!work]], [rooms, saved])
    end

    it "fetches a photo from its channel and keeps it for the open episode" do
      serve do
        channel.say("", id: "$1", attachments: [Attachments.photo("a")])
        channel.take(1)
      end

      files = Dir.children(File.join(state_dir, "runtime/media"))

      assert_equal([Digest::SHA256.hexdigest("GIF89a of a")], files)
    end

    it "does not answer someone who is not allowed" do
      serve do
        channel.say("Let me in", sender: "@stranger")
        channel.say("Hello?")
        channel.take(1)
      end

      assert_equal([[], 1], [channel.rest, out.string.lines.size])
    end

    it "closes a quiet episode while nobody writes" do
      sessions = SavedEpisode.start_in(state_dir)
      serve { SavedEpisode.wait_until_closed(sessions) }

      assert_equal(["quiet"], SavedEpisode.closings(sessions))
    end

    it "runs the jobs that are due, in the chat and beside it" do
      serve do
        channel.say("Hello?")
        channel.take(1)
      end

      jobs = [false, true].map do |quiet|
        {
          "name" => quiet ? "check" : "brief",
          "cron" => "* * * * *",
          "prompt" => "News?",
          "channel" => "matrix",
          "quiet" => quiet
        }
      end

      profile.write("schedule.yml", JSON.generate(jobs))
      path = File.join(state_dir, "runtime/last-run.json")
      last_runs = Lyre::State::LastRuns.new(path, Lyre::State::WriteLock.new(state_dir))
      last_runs.watch(%w[brief check], Time.now - 120)
      ScriptedProvider.answer_with(*Array.new(20) { {content: "Rain."} })
      restarted = FakeChannel.new
      running = Thread.new { call(channel: restarted) }
      restarted.wait_until_started
      sent = restarted.take(2)
      Process.kill("TERM", Process.pid)
      running.value

      assert_equal(
        [[["!home", "Rain."]] * 2, "Rain."],
        [sent, Lyre::State::LastRuns.new(path, Lyre::State::WriteLock.new(state_dir)).last_told("check")&.text]
      )
    end

    it "sends a reminder that came due while it was away, also one written by hand" do
      serve do
        channel.say("Hello?")
        channel.take(1)
      end

      folder = FileUtils.mkdir_p(File.join(state_dir, "learned")).first.to_s
      File.write(File.join(folder, "jobs.yml"), "- at: 2026-01-09 09:00 +00:00\n  text: Call the garage.\n")
      restarted = FakeChannel.new
      running = Thread.new { call(channel: restarted) }
      restarted.wait_until_started
      sent = restarted.take(1).first.last
      Process.kill("TERM", Process.pid)
      running.value

      assert_equal("Friday, 9 January, 09:00: Call the garage.", sent.sub(" 2026", ""))
    end

    it "logs a turn with its profile and channel" do
      serve do
        channel.say("Hello?")
        channel.take(1)
      end

      line = JSON.parse(out.string)

      assert_equal(
        ["example", "matrix", "chat", "scripted/model", 1, "completed"],
        line.values_at("profile", "channel", "role", "model", "steps", "stop_reason")
      )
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

        assert_equal(
          [0, [["!home", "Hello."]], %i[start stop close]],
          [status, channel.rest, channel.events - %i[typing typed]]
        )
      end
    end

    it "sends an answer until it arrives, before a later one, without running its turn again" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      sent = []
      serve do
        channel.refuse(1)
        channel.say("First", id: "$1")
        channel.say("retry", id: "$2")
        sent = channel.take(2)
      end

      assert_equal(
        [[["!home", "One."], ["!home", "Two."]], "a text was not sent; trying again until it is"],
        [sent, err.string.lines(chomp: true).last]
      )
    end

    it "sends an answer after a restart that was not sent before Lyre closed" do
      ScriptedProvider.answer_with({content: "One."})
      unreachable = FakeChannel.new.tap { |channel| channel.refuse(100) }
      running = Thread.new { call(channel: unreachable) }
      unreachable.wait_until_started
      unreachable.say("First", id: "$1")
      sleep(0.01) until err.string.include?("not sent")
      Process.kill("TERM", Process.pid)
      running.value
      sent = []
      serve do
        channel.move_to("s1")
        sent = channel.take(1)
      end

      assert_equal([[["!home", "One."]], []], [sent, channel.rest])
    end

    it "answers a message after a restart that it had not noted when it was killed" do
      noted = kill_when do |channel|
        channel.define_singleton_method(:say) { |*, **| Process.kill("KILL", Process.pid) }
      end

      assert_equal([[], [["!home", "Hello."]]], [noted, sent_after_restart])
    end

    it "says after a restart that it was killed during a turn, and runs it again on retry" do
      noted = kill_when do
        provider = Riffer::Providers::Mock.new
        provider.define_singleton_method(:execute_stream) { |*| Process.kill("KILL", Process.pid) }
        ScriptedProvider.register { provider }
      end

      sent = sent_after_restart(2) { |channel| channel.say("retry", id: "$retry") }

      assert_equal(
        [%w[received started], [["!home", Lyre::Actor::INTERRUPTED], ["!home", "Hello."]]],
        [noted, sent]
      )
    end

    it "sends the answer again with the same id when it was killed before it knew that it was sent" do
      id_file = File.join(state_dir, "id")
      noted = kill_when do |channel|
        channel.define_singleton_method(:send_text) { |*, id:|
          File.write(id_file, id) && Process.kill("KILL", Process.pid)
        }
      end

      assert_equal(
        [%w[received started text], [["!home", "Hello."]], [File.read(id_file)]],
        [noted.first(3), sent_after_restart, channel.ids]
      )
    end

    it "puts back the previous signal handlers" do
      handler = -> (_signal) { }
      original = Signal.trap("TERM", handler)
      serve { nil }

      assert_same(handler, Signal.trap("TERM", original))
    end
  end
end
