# frozen_string_literal: true

require "test_helper"
require "support/fake_channel"
require "support/owner_prompt"
require "tmpdir"

describe Lyre::Daemon::Router do
  let(:dir) { Dir.mktmpdir }
  let(:channel) { FakeChannel.new }
  let(:log) { [] }
  let(:asked) { [] }
  let(:now) { Time.at(100_000) }

  after { FileUtils.remove_entry(dir) }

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
    %i[post tell resume].each do |name|
      actor.define_singleton_method(name) { |said, _output| asked << [name, room, said] }
    end

    actor.define_singleton_method(:close) { yield(room) }
    actor
  end

  def post(room, text) = [:post, room, OwnerPrompt.build(text, ref: "$#{text}")]

  def say(text, id: "$#{text}", room: "!home", sender: "@owner", age: 0, channel: self.channel())
    channel.say(text, id:, room:, sender:, sent_at: now - age)
  end

  def restart(**)
    restarted = FakeChannel.new
    start(channel: restarted, **)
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
      journal.start("$One", failed)
      asked.clear
      restart.move_to("s1")

      assert_equal([[:resume, "!home", failed]], asked)
    end

    it "resumes a message after a restart that got a notice in place of a turn" do
      start
      say("One")
      journal.write("$One", "I was away.", last: true)
      asked.clear
      restart.move_to("s1")

      assert_equal([[:resume, "!home", nil]], asked)
    end

    it "resumes a message after a restart that was answered without a text" do
      start
      say("One")
      journal.answer("$One")
      asked.clear
      restart.move_to("s1")

      assert_equal([[:resume, "!home", nil]], asked)
    end

    it "forgets a waiting message whose sender is not allowed any more" do
      start
      say("One")
      asked.clear
      restart(allowed: []).move_to("s1")

      assert_equal([[], []], [asked, journal.entries])
    end

    it "answers a message that is 15 minutes old" do
      start
      say("One", age: 15 * 60)

      assert_equal([post("!home", "One")], asked)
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
        [asked, journal.entries.map { |entry| entry.message.id }]
      )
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
