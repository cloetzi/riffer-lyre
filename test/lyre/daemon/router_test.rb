# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/fake_channel"
require "support/owner_prompt"
require "tmpdir"

describe Lyre::Daemon::Router do
  let(:dir) { Dir.mktmpdir }
  let(:channel) { FakeChannel.new }
  let(:log) { [] }
  let(:asked) { [] }

  after do
    @restarted&.close
    FileUtils.remove_entry(dir)
  end

  def now = @now || Time.at(100_000)

  def journal = Lyre::State::Journal.new(File.join(dir, "matrix.jsonl"), Lyre::State::WriteLock.new(dir))

  def start(channel: self.channel(), allowed: ["@owner"], broken: -> (_problem) { }, &)
    clock = -> { now }
    router = Lyre::Daemon::Router.new(channel, journal, allowed:, clock:, log: log.method(:<<)) { |room, tell|
      @tell = tell
      actor(room, &)
    }
    router.start(broken:)
    router
  end

  def actor(room)
    asked = self.asked()
    actor = Object.new
    %i[post tell say resume].each do |name|
      actor.define_singleton_method(name) { |said, _output, **job| asked << [name, room, said, *job.values] }
    end

    actor.define_singleton_method(:close) { yield(room) }
    actor
  end

  def post(room, text, age: 0)
    [:post, room, Lyre::TimeStamp.owner_prompt(text, sent_at: now - age, ref: "$#{text}")]
  end

  def write(cause, text, last:) = journal.write(cause, "!home", text, last:)

  def say(text, id: "$#{text}", room: "!home", sender: "@owner", age: 0, channel: self.channel(), reply_to: nil)
    channel.say(text, id:, room:, sender:, sent_at: now - age, reply_to:)
  end

  def restart(**)
    restarted = FakeChannel.new
    @restarted = start(channel: restarted, **) { nil }
    restarted
  end

  describe "#start" do
    it "starts the channel at the position that it reached" do
      start
      channel.move_to("s1")

      assert_equal([nil, "s1"], [channel.position, restart.position])
    end

    it "drops a message from someone who is not allowed and logs neither sender nor text" do
      start
      say("Hello", sender: "@Owner")

      assert_equal(
        [[], [], ["channel matrix: ignored a message from someone who is not allowed"]],
        [asked, journal.entries, log]
      )
    end

    it "passes the messages of a room to its actor" do
      start
      say("One")
      say("Two")
      say("Three", room: "!work")

      assert_equal([post("!home", "One"), post("!home", "Two"), post("!work", "Three")], asked)
    end

    it "puts a piece of the message in front that a reply is about, and keeps the owner's words apart" do
      start
      say("One")
      say("stop", id: "$2", reply_to: "$One")
      text = "[In reply to: \"One\"]\nstop"
      prompt = Lyre::TimeStamp.owner_prompt("stop", text:, sent_at: now, ref: "$2")

      assert_equal([:post, "!home", prompt], asked.last)
    end

    it "passes on the attachments, with a word for each behind the owner's own words" do
      start
      channel.say("", id: "$1", sender: "@owner", sent_at: now, attachments: [Attachments.photo])
      prompt = Lyre::TimeStamp.owner_prompt(
        "",
        text: "[photo]",
        sent_at: now,
        ref: "$1",
        attachments: [Attachments.photo]
      )

      assert_equal([[:post, "!home", prompt]], asked)
    end

    it "ignores that a message replies to one that Lyre does not know" do
      start
      say("One", reply_to: "$unknown")

      assert_equal([post("!home", "One")], asked)
    end

    it "gives an actor the way to tell that it broke down" do
      problems = []
      start(broken: problems.method(:<<).to_proc)
      say("One")
      @tell.call("gone")

      assert_equal(["gone"], problems)
    end

    it "drops a message that arrives again after a restart" do
      start
      say("One")
      journal.finish("$One")
      say("One", channel: restart)

      assert_equal([post("!home", "One")], asked)
    end

    it "answers a message after a restart that was still waiting, before newer ones" do
      start
      say("One")
      asked.clear
      say("Two", channel: restart)

      assert_equal([post("!home", "One"), post("!home", "Two")], asked)
    end

    it "resumes a message after a restart whose turn had started" do
      failed = OwnerPrompt.build("The failed question")
      start
      say("One")
      journal.start("$One", [failed])
      asked.clear
      restart.move_to("s1")

      assert_equal([[:resume, "!home", [failed]]], asked)
    end

    it "resumes the messages of one turn together" do
      start
      %w[One Two Three].each { |text| say(text) }
      one, two, = %w[One Two].map { |text| OwnerPrompt.build(text, ref: "$#{text}") }
      journal.start("$One", [one])
      journal.join("$One", two)
      asked.clear
      restart.move_to("s1")

      assert_equal([[:resume, "!home", [one, two]], post("!home", "Three")], asked)
    end

    it "sends the rest of a finished answer after a restart and forgets its message" do
      start
      say("One")
      say("Two")
      write("$One", "Let me look.", last: false)
      write("$One", "Noon.", last: true)
      journal.answer("$Two")
      asked.clear
      restarted = restart
      restarted.move_to("s1")
      sent = restarted.take(2)
      sleep(0.01) until journal.entries.empty?

      assert_equal([[%w[!home Noon.]], []], [sent.drop(1), asked])
    end

    it "sends a waiting text after a restart, also when its turn was cut off" do
      start
      say("One")
      journal.start("$One", [OwnerPrompt.build("One")])
      write("$One", "Let me look.", last: false)
      asked.clear
      restarted = restart
      restarted.move_to("s1")

      assert_equal([[["!home", "Let me look."]], 1], [restarted.take(1), asked.size])
    end

    it "forgets a waiting message whose sender is not allowed any more, and its texts" do
      start
      say("One")
      write("$One", "Noon.", last: true)
      asked.clear
      restart(allowed: []).move_to("s1")

      assert_equal([[], [], []], [asked, journal.entries, journal.texts])
    end

    it "answers a message that is 15 minutes old" do
      start
      say("One", age: 15 * 60)

      assert_equal([post("!home", "One", age: 15 * 60)], asked)
    end

    it "skips older messages and says so once in each room" do
      start
      %w[One Two].each { |text| say(text, age: 901) }
      say("Three", age: 901, room: "!work")
      channel.move_to("s1")
      channel.move_to("s2")
      note = "I was away and skipped %s more than 15 minutes old. Please send again what still matters."

      assert_equal(
        [
          [
            [:tell, "!home", format(note, "2 messages that were")],
            [:tell, "!work", format(note, "a message that was")]
          ],
          %w[$Two $Three]
        ],
        [asked, journal.entries.map { |entry| entry.cause.id }]
      )
    end
  end

  describe "#run" do
    def run_brief(router, id = "run-1") = router.run(id, "The morning brief", source: "job")

    def brief = [:post, "!home", OwnerPrompt.build("The morning brief", ref: "run-1", source: "job")]

    it "refuses a turn after closing" do
      router = start.tap(&:close)

      assert_raises_with_message(ClosedQueueError, "the channel is closed") { run_brief(router) }
    end

    it "starts nothing as long as nobody who is allowed has written" do
      router = start
      say("Hello", sender: "@stranger")

      assert_equal([false, [], []], [run_brief(router), asked, journal.entries])
    end

    it "starts a turn in the room that the owner wrote in last, also after a restart" do
      start
      say("One", room: "!work")
      say("Two")
      %w[$One $Two].each { |id| journal.finish(id) }
      asked.clear
      started = run_brief(start(channel: FakeChannel.new))

      assert_equal([true, [brief]], [started, asked])
    end

    it "recovers what was open before it" do
      start
      say("One")
      asked.clear
      run_brief(start(channel: FakeChannel.new))

      assert_equal([post("!home", "One"), brief], asked)
    end

    it "starts a turn again after a restart that was still waiting" do
      router = start
      say("One")
      journal.finish("$One")
      run_brief(router)
      asked.clear
      restart.move_to("s1")

      assert_equal([brief], asked)
    end

    it "resumes a turn after a restart that had started" do
      router = start
      say("One")
      journal.finish("$One")
      run_brief(router)
      journal.start("run-1", [brief.last])
      asked.clear
      restart.move_to("s1")

      assert_equal([[:resume, "!home", [brief.last]]], asked)
    end

    it "skips a turn after a restart that waited for more than 15 minutes, and logs that" do
      router = start
      say("One")
      journal.finish("$One")
      run_brief(router)
      asked.clear
      @now = now + 901
      restart.move_to("s1")

      assert_equal(
        [
          [],
          [],
          ["a turn that waited since before the start was skipped, because it is more than 15 minutes old"]
        ],
        [asked, journal.entries, log]
      )
    end
  end

  describe "#say" do
    def say_call(router) = router.say("garage-1", "Call the garage.", job: "garage")

    it "says a text in the room that the owner wrote in last" do
      router = start
      before = say_call(router)
      say("One")
      asked.clear

      assert_equal(
        [false, true, [[:say, "!home", "Call the garage.", "garage"]]],
        [before, say_call(router), asked]
      )
    end

    it "says it once when it is told twice" do
      router = start
      say("One")
      asked.clear
      answers = Array.new(2) { say_call(router) }

      assert_equal([[true, true], 1], [answers, asked.size])
    end

    it "says it after a restart that was still waiting, however old it is" do
      router = start
      say("One")
      journal.finish("$One")
      say_call(router)
      asked.clear
      @now = now + 901
      restart.move_to("s1")

      assert_equal([[:say, "!home", "Call the garage.", "garage"]], asked)
    end
  end

  describe "#last_room" do
    it "is the room that the owner wrote in last, also after a restart" do
      router = start
      before = router.last_room
      say("One", room: "!work")
      restart

      assert_equal([nil, "!work", "!work"], [before, router.last_room, @restarted.last_room])
    end
  end

  describe "#stop" do
    it "stops the channel" do
      start.stop

      assert_equal(%i[start stop], channel.events)
    end
  end

  describe "#close" do
    it "closes the channel only after the actors, because running turns still send their answers" do
      closing = []
      router = start { closing = channel.events.dup }
      say("One")
      router.close

      assert_equal([[:start], %i[start close]], [closing, channel.events])
    end

    it "closes all actors at the same time, because each may wait for its turn" do
      closing = Queue.new
      met = Queue.new
      router = start do |room|
        closing << room
        met << (closing.size == 2 || !met.pop(timeout: 10).nil?)
      end

      %w[!home !work].each { |room| say("Hello", id: room, room:) }
      router.close

      assert_equal(2, closing.size)
    end
  end
end
