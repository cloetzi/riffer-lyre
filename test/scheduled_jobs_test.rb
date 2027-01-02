# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/conversation_folder"
require "support/fake_channel"
require "support/jobs"
require "support/matrix_settings"
require "tmpdir"

describe "scheduled jobs" do
  let(:dir) { Dir.mktmpdir }
  let(:folder) {
    ConversationFolder.new({"timezone" => "Europe/Zurich", "channels" => {"matrix" => MatrixSettings::WRITTEN}})
  }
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
      conversations = folder.conversations(agent.episodes, agent.fingerprint)
      routers = {}
      reminders = Lyre::Daemon::Reminders.new(Lyre::Reminders.new(folder.learned), last_runs, routers, on: true, log:)
      quiet, chat = jobs.partition(&:quiet)
      quiet_times = Lyre::Schedule::Timetable.new(last_runs) { quiet + reminders.quiet_jobs }
      side_turn = lambda do |_channel|
        Lyre::SideTurn
          .new(
            agent,
            sessions: folder.sessions,
            learned: folder.learned,
            clock:,
            on_turn: -> (*) { },
            run_ruby: nil
          ) { |room|
            conversations.episodes(room).carried
          }
      end

      quiet_jobs = Lyre::Daemon::QuietJobs.new(quiet_times, last_runs, routers, clock:, log:, &side_turn)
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
          @conversation = Lyre::Conversation.new(
            agent:,
            episodes: conversations.episodes(room),
            learned: folder.learned,
            forgetting: folder.forgetting(conversations),
            news: conversations.news(room),
            offers: conversations.offers(room),
            approvals: folder.approvals,
            photos: folder.photos,
            clock:
          )
          attachments = folder.attachments(room, conversations)
          Lyre::Actor.new(@conversation, attachments:, background: @background, log:, broken:)
        }
      routers["matrix"] = router
      router.start(broken: -> (_problem) { })
      @jobs = Lyre::Daemon::Jobs.new(
        jobs.map(&:name),
        Lyre::Schedule::Timetable.new(last_runs) { chat },
        last_runs,
        routers,
        reminders:,
        quiet: quiet_jobs,
        background: @background,
        clock:,
        log:
      )
      @jobs.run_due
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
    prompt = Lyre::Prompt.new(text: "What is on today?", source: "job", ref: "brief-1", said: nil, attachments: [])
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
    provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
      waiting.pop
      super(params, events, **kwargs)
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
      provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
        messages.shift.call
        super(params, events, **kwargs)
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

  describe "that the owner sets in the chat" do
    let(:quote) { "Please tell me later" }

    def set(**arguments) = {tool_calls: [{name: "reminders", arguments: {action: "add", quote:, **arguments}}]}

    def ask(*steps)
      provider = ScriptedProvider.follow(*steps)
      channel.say(quote, sent_at: folder.now)
      provider
    end

    def reminders = Lyre::Reminders.new(folder.learned).all

    it "send a text once, at its time, also while the model is down" do
      sent = serve do
        ask(set(when: "20m", what: "Tea is ready."), {content: "Done."}, Riffer::Error.new("down"))
        told = channel.take(2).map(&:last)
        tick(at(7, 19))
        before = channel.rest
        tick(at(7, 20))
        tick(at(7, 21))
        [told, before, channel.take(1), channel.rest]
      end

      assert_equal(
        [["Saturday, 26 December, 08:20: Tea is ready.", "Done."], [], [["!home", "Tea is ready."]], [], []],
        [*sent, reminders]
      )
    end

    it "are part of the chat, so the owner can reply" do
      provider = nil
      serve do
        provider = ask(set(when: "1h", what: "How was the interview?"), {content: "Done."}, {content: "Great!"})
        channel.take(2)
        tick(at(8))
        channel.take(1)
        write("It went well")
      end

      assert_includes(seen(provider, 2).fetch(-2), "How was the interview?")
    end

    it "arrive after a restart, with the time they were meant for" do
      serve do
        ask(set(when: "2026-12-26 09:00", what: "Call the garage."), {content: "Done."})
        channel.take(2)
      end

      restarted = FakeChannel.new
      sent = serve(channel: restarted, at: at(12, day: 28)) { restarted.take(1) }

      assert_equal([[["!home", "Saturday, 26 December, 09:00: Call the garage."]], []], [sent, restarted.rest])
    end

    it "come at the same local time after the clocks have changed" do
      sent = serve(at: Time.utc(2027, 3, 27, 10)) do
        ask(set(when: "0 9 * * *", what: "Drink water."), {content: "Done."})
        told = channel.take(2).first.last
        tick(Time.utc(2027, 3, 27, 10, 1))
        tick(Time.utc(2027, 3, 28, 6, 59))
        before = channel.rest
        tick(Time.utc(2027, 3, 28, 7))
        [told, before, channel.take(1).first.last]
      end

      assert_equal(
        ["Again and again (0 9 * * *), next on Sunday, 28 March, 09:00: Drink water.", [], "Drink water."],
        sent
      )
    end

    it "do something beside the chat again and again, and tell only what matters" do
      sent = serve do
        ask(
          set(when: "0 * * * *", task: true, what: "Is the parcel there?"),
          {content: "Done."},
          {content: "NOTHING"},
          {content: "The parcel is there."}
        )
        channel.take(2)
        tick(at(7, 1))
        tick(at(8))
        silent = channel.rest
        tick(at(9))
        [silent, channel.take(1).first.last]
      end

      assert_equal([[], "The parcel is there."], sent)
    end

    it "do something once in the chat, where a job can't set another one" do
      quote = self.quote()
      sent = serve do
        ask(
          set(when: "1h", task: true, what: "Look at my calendar"),
          {content: "Done."},
          set(when: "1h", what: "Again", quote:),
          {content: "Nothing clashes."}
        )
        channel.take(2)
        tick(at(8))
        channel.take(1).first.last
      end

      assert_equal(["Nothing clashes.", []], [sent, reminders])
    end
  end

  describe "that Lyre offers in the chat" do
    let(:said) { "I have an interview today" }
    let(:line) { "Saturday, 26 December, 19:00: How did it go?" }
    let(:question) { "Shall I check in with you then? Answer \"yes\" and I will.\n#{line}" }

    def offer(**arguments)
      given = {action: "offer", quote: said, when: "today 19:00", what: "How did it go?", **arguments}
      {tool_calls: [{name: "reminders", arguments: given}]}
    end

    def mention(*steps)
      provider = ScriptedProvider.follow(offer, {content: "Good luck."}, *steps)
      channel.say(said, sent_at: folder.now)
      asked = channel.take(2).map(&:last)
      Timeout.timeout(FakeChannel::WAIT_SECONDS) { sleep(0.01) until @conversation.question.delivered }
      [provider, asked]
    end

    def reminders = Lyre::Reminders.new(folder.learned).all

    it "ask one short question at their time, with the owner's words, after a yes" do
      sent = serve do
        provider, asked = mention({content: "So how was it."})
        accepted = write("Yes!")
        tick(at(18))
        [asked, accepted, channel.take(1).first.last, seen(provider, 2).last[/owner said: "(.*)"/, 1]]
      end

      assert_equal(
        [["Good luck.", question], "I will. #{line}", "So how was it.", said, []],
        [*sent, reminders]
      )
    end

    it "say nothing when the owner has told it meanwhile" do
      sent = serve do
        mention({content: "Congratulations!"}, {content: "NOTHING"})
        write("yes")
        write("I got the job")
        tick(at(18))
        tick(at(18, 1))
        channel.rest
      end

      assert_equal([[], []], [sent, reminders])
    end

    it "are over with any other message" do
      sent = serve do
        mention({content: "They will."}, {content: "Yes to what."})
        [write("I hope they like me"), write("yes")]
      end

      assert_equal([["They will.", "Yes to what."], []], [sent, reminders])
    end

    it "are over when their time has come before the yes" do
      sent = serve do
        mention({content: "Yes to what."})
        write("yes", sent_at: folder.now = at(18))
      end

      assert_equal(["Yes to what.", []], [sent, reminders])
    end

    it "come once a day" do
      provider = nil
      serve do
        provider, = mention(offer(when: "tomorrow 09:00", quote: "And the exam is tomorrow"), {content: "Good luck."})
        write("And the exam is tomorrow")
      end

      assert_match(/something was offered today already/, seen(provider, 3).last)
    end
  end
end
