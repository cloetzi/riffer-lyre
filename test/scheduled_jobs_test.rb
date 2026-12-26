# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/conversation_folder"
require "support/fake_channel"
require "support/jobs"
require "tmpdir"

describe "scheduled jobs" do
  let(:dir) { Dir.mktmpdir }
  let(:folder) { ConversationFolder.new }
  let(:channel) { FakeChannel.new }
  let(:log) { [] }

  before do
    ScriptedProvider.answer_with
    folder.now = Time.utc(2026, 12, 26, 7)
  end

  after do
    ScriptedProvider.unregister
    folder.remove
    FileUtils.remove_entry(dir)
  end

  def serve(*jobs, channel: self.channel(), at: folder.now)
    folder.now = at
    clock = -> { folder.now }
    log = self.log.method(:<<).to_proc
    folder.open_agent do |agent|
      last_runs = Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir))
      last_runs.watch(jobs.map(&:name), clock.call)
      conversations = folder.conversations(agent.episodes, agent.fingerprint)
      quiet, chat = jobs.partition(&:quiet).map { |some| Lyre::Schedule::Timetable.new(some, last_runs) }
      routers = {}
      side_turn = lambda do |_channel|
        Lyre::SideTurn
          .new(agent, sessions: folder.sessions, learned: folder.learned, clock:, on_turn: -> (*) { }) { |room|
            conversations.episodes(room).carried
          }
      end

      quiet_jobs = Lyre::Daemon::QuietJobs.new(quiet, last_runs, routers, clock:, log:, &side_turn)
      @background = Lyre::Background.new(conversations, [quiet_jobs], clock:, log:)
      journal = Lyre::State::Journal.new(File.join(dir, "matrix.jsonl"), Lyre::State::WriteLock.new(dir))
      router = Lyre::Daemon::Router
        .new(
          channel,
          journal,
          allowed: ["@owner:example.org"],
          clock:,
          log:
        ) { |room, broken|
          conversation = Lyre::Conversation.new(
            agent:,
            episodes: conversations.episodes(room),
            learned: folder.learned,
            news: conversations.news(room),
            clock:
          )
          Lyre::Actor.new(conversation, background: @background, log:, broken:)
        }
      routers["matrix"] = router
      router.start(broken: -> (_problem) { })
      @jobs = Lyre::Daemon::Jobs.new(chat, last_runs, routers, quiet: quiet_jobs, background: @background, clock:, log:)
      yield
    ensure
      router.close
    end
  end

  def write(text, sent_at: folder.now)
    channel.say(text, sent_at:)
    channel.take(1).first.last
  end

  def tick(time)
    folder.now = time
    @jobs.run_due
    sleep(0.01) while @background.seconds_to_wait.nil?
    @background.run_due
  end

  def at(hour, minute = 0, day: 26) = Time.utc(2026, 12, day, hour, minute)

  def answer_with(*answers) = ScriptedProvider.answer_with(*answers.map { |content| {content:} })

  def seen(provider, call)
    provider.calls.fetch(call).fetch(:messages).drop(1).then { |messages| ConversationFolder.texts(messages) }
  end

  it "answers in the chat when a job is due, and the owner can reply" do
    provider = answer_with("Hello.", "Rain at noon.", "Until two.")
    sent = serve(Jobs.build) do
      write("Hi")
      tick(at(7, 29))
      tick(at(7, 30))
      tick(at(7, 31))
      [channel.take(1), write("How long?"), channel.rest]
    end

    asked = seen(provider, 2)

    assert_equal(
      [[[["!home", "Rain at noon."]], "Until two.", []], 3, "Rain at noon."],
      [sent, provider.calls.size, asked.fetch(-2)]
    )
  end

  it "runs a missed job once after a start, however often it was missed" do
    answer_with("Hello.", "Rain at noon.")
    serve(Jobs.build) { write("Hi") }
    restarted = FakeChannel.new
    sent = serve(Jobs.build, channel: restarted, at: at(8, 15, day: 29)) do
      tick(at(8, 15, day: 29))
      tick(at(8, 16, day: 29))
      restarted.take(1)
    end

    assert_equal([[["!home", "Rain at noon."]], []], [sent, restarted.rest])
  end

  it "leaves out a job that was missed for longer than it catches up" do
    answer_with("Hello.")
    serve(Jobs.build) { write("Hi") }
    restarted = FakeChannel.new
    serve(Jobs.build, channel: restarted, at: at(8, 31)) { tick(at(8, 31)) }

    assert_empty(restarted.rest)
  end

  it "does not run a job again whose run was cut off, but says that it was" do
    answer_with("Hello.", "Rain at noon.")
    serve(Jobs.build) { write("Hi") }
    journal = Lyre::State::Journal.new(File.join(dir, "matrix.jsonl"), Lyre::State::WriteLock.new(dir))
    prompt = Lyre::Prompt.new(text: "What is on today?", source: "job", ref: "brief-1", said: nil)
    journal.receive(Lyre::State::Journal::Run.new(id: "brief-1", room: "!home", prompt:, sent_at: at(7, 30)))
    journal.start("brief-1", [prompt])
    Lyre::State::LastRuns.new(File.join(dir, "last-run.json"), Lyre::State::WriteLock.new(dir)).start(
      "brief",
      at(7, 30)
    )
    restarted = FakeChannel.new
    sent = serve(Jobs.build, channel: restarted, at: at(7, 32)) do
      restarted.move_to("s1")
      tick(at(7, 32))
      restarted.take(1)
    end

    assert_equal([[["!home", Lyre::Actor::INTERRUPTED]], []], [sent, restarted.rest])
  end

  it "waits for the turn that is running" do
    waiting = Queue.new
    provider = Riffer::Providers::Mock.new(responses: ["Hello.", "Rain at noon."].map { |content| {content:} })
    provider.define_singleton_method(:execute_stream) do |params, events|
      waiting.pop
      super(params, events)
    end

    ScriptedProvider.register { provider }
    sent = serve(Jobs.build) do
      channel.say("Hi", sent_at: folder.now)
      folder.now = at(7, 30)
      @jobs.run_due
      before = channel.rest
      2.times { waiting << true }
      [before, channel.take(2).map(&:last)]
    end

    assert_equal([[], ["Hello.", "Rain at noon."]], sent)
  end

  it "lets an episode close although a job runs every hour" do
    answer_with("Hello.", *Array.new(5, "All is well."))
    serve(Jobs.build(cron: "0 * * * *")) do
      write("Hi")
      (8..12).each do |hour|
        tick(at(hour))
        channel.take(1)
      end
    end

    reasons = folder.sessions.list.map do |header|
      folder.sessions.read(header.id).grep(Lyre::State::Closing).map(&:reason)
    end

    assert_equal([["quiet"], []], reasons)
  end

  it "logs that a job was skipped because nobody has written yet" do
    serve(Jobs.build) { tick(at(7, 30)) }

    assert_equal(["job brief: skipped, because nobody has written on matrix yet"], log)
  end

  it "sends nothing when a job has nothing to say" do
    answer_with("Hello.", "NOTHING")
    serve(Jobs.build) do
      write("Hi")
      tick(at(7, 30))
    end

    assert_empty(channel.rest)
  end

  describe "that are quiet" do
    let(:check) { Jobs.build(name: "check", cron: "*/30 * * * *", quiet: true) }

    it "leave the chat as it was when they have nothing to say" do
      provider = answer_with("Hello.", "NOTHING", "Fine.")
      serve(check) do
        write("Hi")
        tick(at(7, 30))
        write("How are you?")
      end

      assert_equal([%w[Hi Hello.], 3], [folder.said("!home").first(2), seen(provider, 2).size])
    end

    it "say something that the owner can reply to" do
      provider = answer_with("Hello.", "The dentist is at 10.", "In Main Street.")
      sent = serve(check) do
        write("Hi")
        tick(at(7, 30))
        [channel.take(1).first.last, write("Where?")]
      end

      assert_equal(
        [["The dentist is at 10.", "In Main Street."], true],
        [sent, seen(provider, 2).join.include?("The dentist is at 10.")]
      )
    end

    it "stop for a message, and wait for their next time" do
      messages = [-> { }, -> { channel.say("Wait", sent_at: folder.now) }, -> { }]
      provider = Riffer::Providers::Mock.new(responses: ["Hello.", "Too late.", "Yes?"].map { |content| {content:} })
      provider.define_singleton_method(:execute_stream) do |params, events|
        messages.shift.call
        super(params, events)
      end

      ScriptedProvider.register { provider }
      serve(check) do
        write("Hi")
        tick(at(7, 30))
        channel.take(1)
        tick(at(7, 31))
      end

      assert_equal(
        [%w[Hi Hello. Wait Yes?], ["job check: ended without an answer: cancelled"]],
        [folder.said("!home"), log]
      )
    end
  end
end
