# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/conversation_folder"
require "support/forgetful_folder"
require "support/mcp_test_server"
require "support/owner_prompt"
require "support/recorded_output"
require "support/saved_episode"
require "support/speech_endpoint"

describe Lyre::Actor do
  let(:folder) { ConversationFolder.new }
  let(:output) { RecordedOutput.new }
  let(:log) { [] }
  let(:background) { folder.background }
  let(:broken) { Queue.new }
  let(:begun) { Queue.new }
  let(:go_on) { Queue.new }

  before { ScriptedProvider.answer_with }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def with_actor(folder: self.folder(), fetch: nil, speech: nil, **)
    folder.open_agent do |agent|
      conversations = folder.conversations(agent.episodes, agent.fingerprint)
      conversation = folder.conversation(agent, episodes: conversations.episodes("room"))
      actor = Lyre::Actor.new(
        conversation,
        attachments: folder.attachments("room", conversations, speech:, &fetch),
        background:,
        log: lambda { |line|
          log << line
        },
        broken: broken.method(:<<).to_proc,
        **
      )
      begin
        yield(actor)
      ensure
        actor.close
      end
    end
  end

  def answer_when_told_to_go_on(*answers)
    provider = Riffer::Providers::Mock.new(responses: answers.map { |content| {content:} })
    began = begun
    continue = go_on
    provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
      events << Riffer::StreamEvents::TextDelta.new("Let me see. ")
      began << true
      continue.pop
      super(params, events, **kwargs)
    end

    ScriptedProvider.register { provider }
    provider
  end

  def fail_once(error, answer)
    provider = Riffer::Providers::Mock.new(responses: [{}, {content: answer}])
    failures = [error]
    provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
      failures.empty? ? super(params, events, **kwargs) : raise(failures.shift)
    end

    ScriptedProvider.register { provider }
    provider
  end

  def blocked_output(&then_do)
    blocked = RecordedOutput.new
    began = begun
    continue = go_on
    blocked.define_singleton_method(:text) do |_piece|
      began << true
      continue.pop
      then_do&.call
    end

    blocked
  end

  def prompt(text, **) = OwnerPrompt.build(text, **)

  def wait_until_begun = begun.pop(timeout: RecordedOutput::WAIT_SECONDS)

  describe "#post" do
    it "refuses a message after closing" do
      ScriptedProvider.answer_with({content: "Hello."})
      actor = with_actor(&:itself)

      assert_raises_with_message(ClosedQueueError, "the conversation is closed") {
        actor.post(prompt("Hello?"), output)
      }
    end

    it "answers messages that arrive during the last answer together, as the next turn" do
      answer_when_told_to_go_on("One.", "Two.")
      with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        actor.post(prompt("Third"), output)
        2.times { go_on << true }
        output.take(2)
      end

      assert_equal([%w[First One. Second Third Two.], 3], [folder.said, output.finished])
    end

    it "keeps what a job asks, retry and what comes after them for later turns" do
      answer_when_told_to_go_on("One.", "Two.", "Three.", "Four.", "Five.")
      with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        actor.post(prompt("Brief", source: "job"), output)
        actor.post(prompt("Third"), output)
        actor.post(prompt("retry"), output)
        5.times { go_on << true }
        output.take(5)
      end

      assert_equal(%w[First One. Second Two. Brief Three. Third Four. retry Five.], folder.said)
    end

    it "takes a message with bytes that are not valid text" do
      ScriptedProvider.answer_with({content: "Hello."})
      with_actor do |actor|
        actor.post(prompt("caf\xE9", ref: nil, said: "caf\xE9"), output)
        output.take(1)
      end

      assert_equal(["caf\u{FFFD}", "Hello."], folder.said)
    end

    ["stop", " STOP!! ", "Stop."].each do |word|
      it "stops the model's answer on #{word.inspect} without passing it on" do
        answer_when_told_to_go_on("One.")
        lines = with_actor do |actor|
          actor.post(prompt("First"), output)
          wait_until_begun
          actor.post(prompt(word), output)
          output.take(2)
        end

        assert_equal(
          [[[:text, "Let me see."], [:notice, "Stopped."]], ["First", "Let me see."]],
          [lines, folder.said]
        )
      end
    end

    it "stops a tool call" do
      events = Queue.new
      server = McpTestServer.modern { |mcp| McpTestServer.define_wait(mcp, events) }
      slow = ConversationFolder.new(mcp_url: server.url)
      ScriptedProvider.answer_with({tool_calls: [{name: "server__wait", arguments: {}}]}, {content: "Too late."})
      lines = with_actor(folder: slow) do |actor|
        actor.post(prompt("Wait"), output)
        events.pop(timeout: RecordedOutput::WAIT_SECONDS)
        actor.post(prompt("stop"), output)
        output.take(1)
      end

      assert_equal([[[:notice, "Stopped."]], []], [lines, output.rest])
    ensure
      events.close
      server.stop
      slow.remove
    end

    it "tells no failure of a turn that was stopped" do
      ScriptedProvider.answer_with({content: "One."})
      broken = blocked_output { raise IOError, "gone" }
      lines = with_actor do |actor|
        actor.post(prompt("First"), broken)
        wait_until_begun
        actor.post(prompt("stop"), broken)
        go_on << true
        broken.take(2)
      end

      assert_equal([[[:text, ""], [:notice, "Stopped."]], ["conversation room: IOError"]], [lines, log])
    end

    it "drops the waiting messages on stop and says how many" do
      answer_when_told_to_go_on("One.")
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        actor.post(prompt("stop"), output)
        actor.post(prompt("Third"), output)
        actor.post(prompt("stop"), output)
        output.take(2)
      end

      assert_equal(
        [[[:text, "Let me see."], [:notice, "Stopped. 2 waiting messages were dropped."]], 5],
        [lines, output.finished]
      )
    end

    it "stops a turn that a message has joined, and drops only what came later" do
      answer_when_told_to_go_on("One.", "Two.")
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        %w[Second Third].each { |text| actor.post(prompt(text), output) }
        go_on << true
        wait_until_begun
        actor.post(prompt("Fourth"), output)
        actor.post(prompt("stop"), output)
        output.take(3)
      end

      assert_equal([[:notice, "Stopped. 1 waiting message was dropped."], 5], [lines.last, output.finished])
    end

    it "ignores stop when nothing is running" do
      ScriptedProvider.answer_with({content: "Hello."})
      lines = with_actor do |actor|
        actor.post(prompt("stop"), output)
        actor.post(prompt("Don't stop"), output)
        output.take(1)
      end

      assert_equal([[[:answer, "Hello."]], ["Don't stop", "Hello."]], [lines, folder.said])
    end

    it "says in one line that a turn failed and logs only the error's class" do
      ScriptedProvider.fail_after("", Riffer::Error.new("overloaded:\n  First"))
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        output.take(2)
      end

      assert_equal(
        [
          [:notice, "The answer failed: overloaded: First (send \"retry\" to try again)"],
          ["conversation room: Riffer::Error"]
        ],
        [lines.last, log]
      )
    end

    it "repeats the failed message on retry" do
      fail_once(Riffer::Error.new("overloaded"), "One.")
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        actor.post(prompt("Retry!"), output)
        output.take(2)
      end

      assert_equal([[:answer, "One."], %w[First One.]], [lines.last, folder.said])
    end

    it "repeats the failed message with the ones that joined it" do
      answer_when_told_to_go_on("One.", "Done.").then do |provider|
        failures = [nil, Riffer::Error.new("overloaded")]
        provider.define_singleton_method(:merge_consecutive_messages) do |messages|
          failure = failures.shift
          failure ? raise(failure) : super(messages)
        end
      end

      with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        actor.post(prompt("Third"), output)
        actor.post(prompt("retry"), output)
        2.times { go_on << true }
        output.take(3)
      end

      assert_equal(%w[First One. Second Third Done.], folder.said)
    end

    it "passes retry on to the model when the last turn did not fail" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      with_actor do |actor|
        actor.post(prompt("First"), output)
        actor.post(prompt("retry"), output)
        output.take(2)
      end

      assert_equal(%w[First One. retry Two.], folder.said)
    end

    it "reads stop and retry in the owner's own words" do
      fail_once(Riffer::Error.new("overloaded"), "One.")
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        actor.post(prompt("[20:15] retry", said: "retry"), output)
        output.take(2)
      end

      assert_equal([:answer, "One."], lines.last)
    end

    it "stops a turn that no message of the owner started" do
      answer_when_told_to_go_on("One.")
      lines = with_actor do |actor|
        actor.post(prompt("The morning brief", source: "job"), output)
        wait_until_begun
        actor.post(prompt("stop"), output)
        output.take(2)
      end

      assert_equal([[:text, "Let me see."], [:notice, "Stopped."]], lines)
    end

    it "takes the word stop for an order only from the owner" do
      ScriptedProvider.answer_with({content: "One."})
      with_actor do |actor|
        actor.post(prompt("stop", source: "job"), output)
        output.take(1)
      end

      assert_equal(["stop"], output.prompts.map(&:text))
    end

    it "saves the lines that it writes into the chat" do
      ScriptedProvider.answer_with({content: "It is", finish_reason: :length})
      with_actor do |actor|
        actor.post(prompt("First"), output)
        output.take(2)
        actor.tell("I was away.", output)
      end

      assert_equal(["The answer is not complete: length", "I was away."], folder.lines)
    end

    it "repeats the failed message also when another one was answered since, but only once" do
      fail_once(Riffer::Error.new("overloaded"), "Two.")
      with_actor do |actor|
        actor.post(prompt("First"), output)
        output.take(2)
        actor.post(prompt("Second"), output)
        2.times { actor.post(prompt("retry"), output) }
        output.take(4)
      end

      assert_equal(%w[First Second First retry], output.prompts.map(&:text))
    end

    it "says why an answer is not complete" do
      ScriptedProvider.answer_with({content: "It is", finish_reason: :length})
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        output.take(2)
      end

      assert_equal([:notice, "The answer is not complete: length"], lines.last)
    end

    it "goes on after the output failed" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      broken = RecordedOutput.new
      failures = 2
      %i[text last_notice].each do |name|
        broken.define_singleton_method(name) do |line|
          failures -= 1
          raise IOError, line if failures >= 0

          super(line)
        end
      end

      lines = with_actor do |actor|
        actor.post(prompt("First"), broken)
        broken.take(1)
        actor.post(prompt("Second"), broken)
        broken.take(1)
      end

      assert_equal([[:answer, "Two."], ["conversation room: IOError"] * 2], [lines.last, log])
    end

    it "continues the conversation after a restart in the middle of it" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      %w[First Second].each do |message|
        with_actor do |actor|
          actor.post(prompt(message), output)
          output.take(1)
        end
      end

      assert_equal(%w[First One. Second Two.], folder.said)
    end

    it "tells when an error ends the conversation for good" do
      failing = blocked_output { raise NotImplementedError, "First" }
      ScriptedProvider.answer_with({content: "One."})
      problem = with_actor do |actor|
        actor.post(prompt("First"), failing)
        go_on << true
        broken.pop(timeout: RecordedOutput::WAIT_SECONDS)
      end

      assert_equal("conversation room: ended by NotImplementedError", problem)
    end

    it "keeps background work away from the message until its answer" do
      answer_when_told_to_go_on("One.")
      waits = with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        during = background.seconds_to_wait
        go_on << true
        output.take(1)
        actor.finish
        [during, background.seconds_to_wait.nil?]
      end

      assert_equal([nil, false], waits)
    end

    it "waits for the review of a full episode before the answer" do
      waited = []
      background.define_singleton_method(:settle) { |id, stopped:| waited << [id, stopped.call] }
      ScriptedProvider.answer_with({content: "Hi."})
      with_actor { |actor| actor.tap { it.post(OwnerPrompt.build("Hello"), output) }.finish }

      assert_equal([["room", false]], waited)
    end

    it "closes when idle and comes back with the next message" do
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      states = folder.open do |conversation|
        actor = Lyre::Actor.new(
          conversation,
          attachments: folder.attachments,
          background:,
          log:,
          broken: broken.method(:<<).to_proc,
          idle_seconds: 0.01
        )
        actor.post(prompt("First"), output)
        output.take(1)
        sleep(0.01) while conversation.open?
        actor.post(prompt("Second"), output)
        output.take(1)
        actor.close
        ConversationFolder.texts(provider.calls.last.fetch(:messages))
      end

      assert_equal(%w[First One. Second], states.last(3))
    end
  end

  describe "#post with a photo" do
    def photo(text, **) = prompt("#{text} [photo]", said: text, attachments: [Attachments.photo(text)], **)

    def names
      folder.entries.grep(Riffer::Rig::Stores::MessageEntry).filter_map { |entry|
        entry.message[:attachments]&.map { |attachment| attachment.fetch(:sha256) }
      }
    end

    def files = Dir.children(File.join(folder.dir, "runtime/media"))

    def file_of(text) = Digest::SHA256.hexdigest("GIF89a of #{text}")

    def slow_fetch
      began = begun
      continue = go_on
      lambda do |reference, stopped|
        began << true
        sleep(0.001) until stopped.call || !continue.empty?
        raise Lyre::Channel::NotFetched, "no answer" if stopped.call

        "GIF89a of #{reference}".b
      end
    end

    def failing_once
      failures = [Lyre::Channel::NotFetched.new("no answer")]
      -> (reference, _stopped) { failures.empty? ? "GIF89a of #{reference}".b : raise(failures.shift) }
    end

    it "keeps the photo and names it in the saved message" do
      provider = ScriptedProvider.answer_with({content: "One."})
      lines = with_actor { |actor|
        actor.post(photo("Look"), output)
        output.wait_until_finished
        output.rest
      }

      assert_equal(
        [
          [[:answer, "One."]],
          [[file_of("Look")]],
          [file_of("Look")],
          "Look [photo]"
        ],
        [lines, names, files, provider.calls.last.fetch(:messages).last.fetch(:content)]
      )
    end

    it "says what it can't take of a message" do
      ScriptedProvider.answer_with({content: "One."})
      voice = prompt("[voice message]", said: "", attachments: [Attachments.photo(kind: "voice")])
      lines = with_actor { |actor|
        actor.post(voice, output)
        output.wait_until_finished
        output.rest
      }

      assert_equal([[:notice, Lyre::Attachments::NO_SPEECH], [:answer, "One."]], lines)
    end

    it "ends the wait for a photo on stop, and asks the model nothing" do
      provider = ScriptedProvider.answer_with({content: "One."})
      lines = with_actor(fetch: slow_fetch) { |actor|
        actor.post(photo("Look"), output)
        wait_until_begun
        actor.post(prompt("stop"), output)
        output.take(1)
      }

      assert_equal([[[:notice, "Stopped."]], [], []], [lines, provider.calls, files])
    end

    it "fetches it again on retry" do
      ScriptedProvider.answer_with({content: "One."})
      lines = with_actor(fetch: failing_once) { |actor|
        actor.post(photo("Look"), output)
        failure = output.take(1)
        actor.post(prompt("retry"), output)
        failure + output.take(1)
      }

      assert_equal(
        [
          [
            [:notice, "The answer failed: no answer (send \"retry\" to try again)"],
            [:answer, "One."]
          ],
          [[file_of("Look")]]
        ],
        [lines, names]
      )
    end

    def join_a_photo(**)
      answer_when_told_to_go_on("One.", "Two.", "Three.")
      with_actor(**) do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        actor.post(photo("Look"), output)
        go_on << true
        wait_until_begun
        yield(actor)
      end
    end

    it "keeps a photo whose message joins a turn" do
      join_a_photo do
        go_on << true
        3.times { output.wait_until_finished }
      end

      assert_equal(
        [["First", "One.", "Second", "Look [photo]", "Two."], [[file_of("Look")]], [file_of("Look")]],
        [folder.said, names, files]
      )
    end

    it "answers a message on its own whose photo could not be fetched to join a turn" do
      join_a_photo(fetch: failing_once) do
        2.times { go_on << true }
        3.times { output.wait_until_finished }
      end

      assert_equal(
        [["First", "One.", "Second", "Two.", "Look [photo]", "Three."], [[file_of("Look")]]],
        [folder.said, names]
      )
    end

    it "drops a message on stop whose photo is being fetched to join a turn" do
      join_a_photo(fetch: slow_fetch) do |actor|
        actor.post(prompt("stop"), output)
        4.times { output.wait_until_finished }
      end

      assert_equal(
        [
          [[:answer, "Let me see. One."], [:notice, "Stopped. 1 waiting message was dropped."]],
          %w[First One. Second],
          []
        ],
        [output.rest, folder.said, files]
      )
    end

    it "drops it also when the photo arrives after the stop" do
      began = begun
      continue = go_on
      fetch = lambda do |_reference, _stopped|
        began << true
        continue.pop
        "GIF89a".b
      end

      join_a_photo(fetch:) do |actor|
        actor.post(prompt("stop"), output)
        go_on << true
        4.times { output.wait_until_finished }
      end

      assert_equal(
        [[:notice, "Stopped. 1 waiting message was dropped."], %w[First One. Second], []],
        [output.rest.last, folder.said, files]
      )
    end
  end

  describe "#post with a voice message" do
    let(:heard) { ["Call Ann."] }
    let(:transcripts) { Queue.new }
    let(:endpoint) do
      heard.each { |text| transcripts << SpeechEndpoint.text(text) }
      answers = transcripts
      SpeechEndpoint.new(-> { answers.pop(timeout: RecordedOutput::WAIT_SECONDS) })
    end

    after do
      transcripts.close
      endpoint.stop
    end

    def voice(ref = "1")
      audio = Attachments.photo("voice #{ref}", kind: "voice").with(media_type: "audio/ogg")
      prompt("[voice message]", ref:, said: "", attachments: [audio])
    end

    def with_ears(&)
      speech = Lyre::Config::Speech.new(url: endpoint.url, key: nil, model: "whisper", timeout: 30)
      with_actor(speech:, &)
    end

    def post_in_turn(*prompts)
      with_ears do |actor|
        prompts.each do |sent|
          actor.post(sent, output)
          output.wait_until_finished
        end
      end

      output.rest
    end

    def saved = folder.episodes.flatten.select { |message| message[:source] == "owner" }

    it "says what it heard, answers it, and saves it as the owner's words without the audio" do
      provider = ScriptedProvider.answer_with({content: "Done."})
      lines = post_in_turn(voice)

      assert_equal(
        [
          [[:notice, "Heard: \"Call Ann.\""], [:answer, "Done."]],
          "[voice message] Call Ann.",
          [["Call Ann.", ["heard"]]],
          []
        ],
        [
          lines,
          provider.calls.last.fetch(:messages).last.fetch(:content),
          saved.map { |message| [message.fetch(:said), message.fetch(:attachments).map { |sent| sent.fetch(:kind) }] },
          Dir.children(File.join(folder.dir, "runtime/media"))
        ]
      )
    end

    it "hears two that wait in a row, in their order" do
      heard << "And Bob."
      answer_when_told_to_go_on("One.", "Two.", "Three.")
      with_ears do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        [voice("1"), voice("2")].each { |sent| actor.post(sent, output) }
        3.times { go_on << true }
        3.times { output.wait_until_finished }
      end

      assert_equal(
        ["First", "One.", "[voice message] Call Ann.", "[voice message] And Bob.", "Two."],
        folder.said
      )
    end

    it "hears one that joins a turn" do
      answer_when_told_to_go_on("One.", "Two.")
      with_ears do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        actor.post(voice, output)
        2.times { go_on << true }
        3.times { output.wait_until_finished }
      end

      assert_equal(
        [["First", "One.", "Second", "[voice message] Call Ann.", "Two."], ["Heard: \"Call Ann.\""]],
        [folder.said, output.rest.filter_map { |kind, line| line if kind == :notice }]
      )
    end

    it "takes a spoken stop or retry for a normal message" do
      heard.replace(["Stop.", "Retry."])
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      post_in_turn(voice("1"), voice("2"))

      assert_equal(["[voice message] Stop.", "One.", "[voice message] Retry.", "Two."], folder.said)
    end

    it "listens again on retry when there was no text" do
      heard.unshift("")
      ScriptedProvider.answer_with({content: "Done."})
      failure, *lines = post_in_turn(voice, prompt("retry"))
      reason = "I couldn't turn the voice message into text: nothing was heard"

      assert_equal(
        [
          [:notice, "The answer failed: #{reason} (send \"retry\" to try again)"],
          [[:notice, "Heard: \"Call Ann.\""], [:answer, "Done."]]
        ],
        [failure, lines]
      )
    end

    it "does not listen again on retry when only the model failed" do
      ScriptedProvider.follow(Riffer::Error.new("overloaded"), {content: "Done."})
      post_in_turn(voice, prompt("retry"))

      assert_equal([1, ["[voice message] Call Ann.", "Done."]], [endpoint.requests.size, folder.said])
    end

    it "listens on retry to one that a restart cut off before its text was there" do
      ScriptedProvider.answer_with({content: "Done."})
      with_ears do |actor|
        actor.resume([voice], [output])
        actor.post(prompt("retry"), output)
        2.times { output.wait_until_finished }
      end

      assert_equal(["[voice message] Call Ann.", "Done."], folder.said)
    end

    it "ends the wait for the text on stop, and asks the model nothing" do
      heard.clear
      provider = ScriptedProvider.answer_with({content: "Done."})
      lines = with_ears do |actor|
        actor.post(voice, output)
        sleep(0.01) until endpoint.requests.any?
        actor.post(prompt("stop"), output)
        output.take(1)
      end

      assert_equal([[[:notice, "Stopped."]], []], [lines, provider.calls])
    end
  end

  describe "#post with a skill to offer" do
    let(:question) { "I worked out how to do \"plan\": Plans\nKeep it for next time? Answer \"yes\" to keep it." }
    let(:kept) { "Kept. I'll use \"plan\" from our next conversation on." }

    before do
      SavedEpisode.start(folder.sessions, id: "old", conversation: "other")
      folder.learned.change(
        [
          Lyre::State::Learned::Edit.new(
            file: "offers/plan/SKILL.md",
            before: nil,
            after: Lyre::SkillText.render("plan", "Plans", "Steps")
          )
        ],
        source: "review",
        episode: "old",
        max_chars: nil
      )
      folder.offers.add("old", "skill", "plan")
    end

    def skill = folder.learned.entries("skills/plan/SKILL.md").size

    def post(*texts, source: "owner")
      with_actor { |actor| texts.flat_map { |text| post_one(actor, text, source) } }
    end

    def post_one(actor, text, source)
      own = RecordedOutput.new
      actor.post(prompt(text, source:), own)
      deadline = Time.now + RecordedOutput::WAIT_SECONDS
      sleep(0.01) until own.finished.positive? || Time.now > deadline
      own.rest
    end

    it "keeps the offer for a turn that the owner starts" do
      ScriptedProvider.answer_with({content: "Good morning."})

      assert_equal([[:answer, "Good morning."]], post("Brief me", source: "job"))
    end

    it "keeps the offer when the answer itself asks something" do
      ScriptedProvider.answer_with({content: "Shall I book it?"}, {content: "Booked."})
      lines = post("Find a table", "yes")

      assert_equal([%i[answer answer notice], question], [lines.map(&:first), lines.last.last])
    end

    it "keeps the offer while other messages wait" do
      answer_when_told_to_go_on("One.", "Two.")
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("retry"), output)
        2.times { go_on << true }
        output.take(3)
      end

      assert_equal(%i[answer answer notice], lines.map(&:first))
    end

    it "offers it once after the answer, and keeps it on yes without asking the model" do
      provider = ScriptedProvider.answer_with({content: "Hello."}, {content: "Bye."})
      lines = post("Hi", "Yes!", "yes")

      assert_equal(
        [[[:answer, "Hello."], [:notice, question], [:notice, kept], [:answer, "Bye."]], 1, 2],
        [lines, skill, provider.calls.size]
      )
    end

    it "offers it again when a job said something before the answer" do
      ScriptedProvider.answer_with({content: "Hello."}, {content: "Yes what."})
      lines = with_actor do |actor|
        actor.post(prompt("Hi"), output)
        output.wait_until_finished
        actor.say("Call.", output, job: "garage")
        output.wait_until_finished
        actor.post(prompt("yes"), output)
        output.take(5)
      end

      assert_equal(
        ["Hello.", question, "Call.", "Yes what.", question],
        lines.map(&:last)
      )
    end

    {"Yes, keep it." => [Lyre::Actor::ONLY_WRITTEN], "What now?" => []}.each do |words, told|
      it "takes a spoken #{words.inspect} for a no" do
        endpoint = SpeechEndpoint.new(SpeechEndpoint.text(words))
        speech = Lyre::Config::Speech.new(url: endpoint.url, key: nil, model: "whisper", timeout: 30)
        ScriptedProvider.answer_with({content: "Hello."}, {content: "One."})
        voice = Attachments.photo(kind: "voice").with(media_type: "audio/ogg")
        lines = with_actor(speech:) do |actor|
          actor.post(prompt("Hi"), output)
          output.wait_until_finished
          actor.post(prompt("[voice message]", said: "", attachments: [voice]), output)
          output.wait_until_finished
          output.rest.map(&:last)
        end

        assert_equal([["Hello.", question, "Heard: \"#{words}\"", *told, "One."], 0], [lines, skill])
      ensure
        endpoint.stop
      end
    end

    ["What now?", "stop", "retry"].each do |words|
      it "takes #{words.inspect} for a no" do
        ScriptedProvider.answer_with({content: "Hello."}, {content: "One."}, {content: "Two."})
        post("Hi", words, "yes")

        assert_equal([0, []], [skill, folder.learned.entries("offers/plan/SKILL.md")])
      end
    end
  end

  describe "#post with a question to forget" do
    let(:forgetful) { ForgetfulFolder.new }
    let(:forget) { {tool_calls: [{name: "forget", arguments: {words: ["Ann"]}}]} }
    let(:said) { "My sister is called Ann" }
    let(:deleted) { "Deleted 1 message. #{Lyre::Forgetting::OUT_OF_REACH}" }

    after { forgetful.remove }

    def told(*answers, texts)
      ScriptedProvider.answer_with(*answers)
      forgetful.talk("room", *texts)
    end

    def left = forgetful.files_with("sister is called Ann")

    def during_request(number, *answers, &)
      provider = ScriptedProvider.answer_with(*answers)
      count = 0
      provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
        yield if (count += 1) == number
        super(params, events, **kwargs)
      end

      provider
    end

    def review
      ScriptedProvider.answer_with(
        {
          tool_calls: [
            {
              name: "remember",
              arguments: {action: "add", file: "USER.md", text: "Sister: Ann", quote: "My sister is called Ann"}
            }
          ]
        },
        {tool_calls: [{name: "write_note", arguments: {text: "The owner said: my sister is called Ann."}}]},
        {content: "Done."}
      )
      folder = forgetful.folder
      conversations = forgetful.conversations
      folder.open_agent do |agent|
        episode = conversations.unreviewed.first
        Lyre::Review
          .new(
            episode,
            conversations:,
            sessions: folder.sessions,
            learned: folder.learned,
            agent:,
            clock: -> { folder.now }
          )
          .run
      end
    end

    it "takes a yes from before the question as a message, and leaves the question open for the next one" do
      actor = nil
      early = -> { actor.post(prompt("yes", ref: nil), output) }
      during_request(2, {content: "Nice."}, forget, {content: "Asked."}, {content: "Yes what."}, &early)
      before = forgetful.with_actor("room") do |opened|
        actor = opened
        [said, "Forget her name"].each { |text| forgetful.post(actor, text, output) }
        output.wait_until_finished
        before = left.size
        forgetful.post(actor, "yes", output)
        before
      end

      lines = output.rest.map(&:last)

      assert_equal([1, ["Asked.", "Yes what.", deleted], []], [before, lines.last(3), left])
    end

    def ask_twice(*answers)
      actor = nil
      early = -> { actor.post(prompt("And her name", ref: nil), output) }
      during_request(2, {content: "Nice."}, forget, {content: "Shall I wait?"}, *answers, &early)
      forgetful.with_actor("room") do |opened|
        actor = opened
        [said, "Forget her name"].each { |text| forgetful.post(actor, text, output) }
        output.wait_until_finished
        forgetful.post(actor, "yes", output)
      end
    end

    it "deletes nothing when the answer to an earlier message asked something after the question" do
      ask_twice({content: "Shall I book it?"}, {content: "Booked."})

      assert_equal([[:answer, "Booked."], false], [output.rest.last, left.empty?])
    end

    it "deletes when that answer asked to delete again" do
      ask_twice(forget, {content: "Shall I wait?"})

      assert_equal([deleted, []], [output.rest.last.last, left])
    end

    it "takes a yes that came after the question, while the answer still runs" do
      actor = nil
      fast = -> { actor.post(prompt("yes", ref: nil), output) }
      during_request(2, forget, {content: "Asked."}, &fast)
      forgetful.with_actor("room") do |opened|
        actor = opened
        forgetful.post(actor, said, output)
        output.wait_until_finished
      end

      assert_equal([["Asked.", deleted], []], [output.rest.map(&:last).last(2), left])
    end

    it "deletes nothing when the owner says no, and lets the model answer" do
      told(forget, {content: "Asked."}, {content: "Fine."}, [said, "no"]) => [*, last]

      assert_equal([[:answer, "Fine."], false], [last, left.empty?])
    end

    it "leaves the words in no file, also when they were noted and carried over" do
      told({content: "Nice."}, {content: "Bye."}, [said, "Good night"])
      forgetful.conversations.episodes("room").close("quiet")
      review
      before = ["is called Ann", "Sister: Ann"].map { |text| forgetful.files_with(text).any? }
      lines = told(forget, {content: "Asked."}, ["Forget my sister's name", "yes"])

      assert_equal(
        [[true, true], [[], []], true],
        [
          before,
          ["is called Ann", "Sister: Ann"].map { |text| forgetful.files_with(text) },
          lines.last.last.start_with?("Deleted 1 message, 1 noted fact and 1 note.")
        ]
      )
    end

    it "goes on in a new episode without the words" do
      provider = ScriptedProvider.answer_with(forget, {content: "Asked."}, {content: "No idea."})
      forgetful.talk("room", said, "yes", "What is she called?")
      seen = ConversationFolder.texts(provider.calls.last.fetch(:messages).drop(1))

      refute_includes(seen.join, "Ann")
    end

    {
      "a stop" => -> (actor, output) { actor.post(OwnerPrompt.build("stop"), output) },
      "a text of a job" => -> (actor, output) { actor.say("Call the garage.", output, job: "garage") },
      "a turn of a job" => -> (actor, output) { actor.post(OwnerPrompt.build("Brief", source: "job"), output) }
    }.each do |name, interrupt|
      it "deletes nothing when #{name} came between the question and the yes" do
        ScriptedProvider.answer_with(forget, {content: "Asked."}, {content: "Yes what."}, {content: "Yes what."})
        forgetful.with_actor("room") do |actor|
          forgetful.post(actor, said, output)
          interrupt.call(actor, output)
          output.wait_until_finished
          forgetful.post(actor, "yes", output)
        end

        refute_empty(left)
      end
    end

    it "deletes nothing when the turn that asked was stopped" do
      actor = nil
      stop = -> { actor.stop(output) }
      during_request(2, forget, {content: "Asked."}, {content: "Yes what."}, &stop)
      forgetful.with_actor("room") do |opened|
        actor = opened
        forgetful.post(actor, said, output)
        output.wait_until_finished
        forgetful.post(actor, "yes", output)
      end

      refute_empty(left)
    end

    it "deletes on retry when the deletion failed after the yes" do
      ScriptedProvider.answer_with(forget, {content: "Asked."})
      forgetful.with_actor("room") do |actor|
        forgetful.post(actor, said, output)
        blocker = "#{File.join(forgetful.folder.dir, left.first)}.new"
        FileUtils.mkdir(blocker)
        forgetful.post(actor, "yes", output)
        FileUtils.rmdir(blocker)
        forgetful.post(actor, "retry", output)
      end

      assert_equal(
        [true, deleted, []],
        [
          *output.rest.map(&:last).last(2).then { |failed, last| [failed.start_with?("The answer failed"), last] },
          left
        ]
      )
    end

    it "makes no offer while the question is open" do
      forgetful.learn("offers/plan/SKILL.md", Lyre::SkillText.render("plan", "Plans", "Steps"))
      SavedEpisode.start(forgetful.folder.sessions, id: "old", conversation: "other")
      forgetful.folder.offers.add("old", "skill", "plan")

      assert_equal(%i[notice answer], told(forget, {content: "Asked."}, [said]).map(&:first))
    end
  end

  describe "#post with a tool that asks" do
    let(:called) { [] }
    let(:settings) { {} }
    let(:server) do
      names = called
      McpTestServer.legacy do |mcp|
        %w[delete send].each do |name|
          mcp.define_tool(name:, description: "Acts", input_schema: {type: "object"}) do
            names << name
            MCP::Tool::Response.new([{type: "text", text: "#{name} ran"}])
          end
        end
      end
    end

    let(:folder) { ConversationFolder.new(settings, mcp_url: server.url, ask: ["*"]) }

    after { server.stop }

    def calling(*names) = {tool_calls: names.map { |name| {name: "server__#{name}", arguments: {}} }}

    def question(name) = [:notice, "Allow `#{name}` on \"server\" without arguments? Answer \"yes\" to allow it."]

    def results(provider)
      messages = provider.calls.last.fetch(:messages)
      ConversationFolder.texts(messages.select { |message| message.fetch(:role).to_s == "tool" })
    end

    def conversation_in(call)
      messages = call.fetch(:messages).reject { |message| message.fetch(:role).to_s == "system" }
      messages.map { |message| message.fetch(:role).to_s }.zip(ConversationFolder.texts(messages))
    end

    def answer(outcome) = Lyre::Mcp::AskingServer::ANSWERS.fetch(outcome)

    it "runs it after a yes, which finishes the yes and is not passed on" do
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "Deleted."})
      yes = RecordedOutput.new
      lines = with_actor do |actor|
        actor.post(prompt("Delete it"), output)
        asked = output.take(1)
        actor.post(prompt("yes"), yes)
        yes.wait_until_finished
        asked + output.take(1)
      end

      assert_equal(
        [
          [question("delete"), [:answer, "Deleted."]],
          ["delete ran"],
          ["delete"],
          ["Delete it", "delete ran", "Deleted."]
        ],
        [lines, results(provider), called, folder.said.reject(&:empty?)]
      )
    end

    it "asks for each call of one answer, one after the other" do
      provider = ScriptedProvider.answer_with(calling("delete", "send"), {content: "Done."})
      lines = with_actor do |actor|
        actor.post(prompt("Do both"), output)
        first = output.take(1) + output.rest
        actor.post(prompt("yes"), output)
        second = output.take(1)
        actor.post(prompt("yes"), output)
        [first, second, output.take(1)]
      end

      assert_equal(
        [[[question("delete")], [question("send")], [[:answer, "Done."]]], ["delete ran", "send ran"]],
        [lines, results(provider)]
      )
    end

    it "takes any other message for a no, and lets the model read it in the same turn" do
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "I kept it."})
      with_actor do |actor|
        actor.post(prompt("Delete it"), output)
        output.take(1)
        actor.post(prompt("Yes, but tomorrow"), output)
        output.take(1)
      end

      assert_equal(
        [[answer(:refused)], "Yes, but tomorrow", []],
        [results(provider), ConversationFolder.texts(provider.calls.last.fetch(:messages)).last, called]
      )
    end

    it "asks no second question before the model has read the other words that answered the first" do
      provider = ScriptedProvider.answer_with(calling("delete", "send"), {content: "I did neither."})
      lines = with_actor do |actor|
        actor.post(prompt("Do both"), output)
        first = output.take(1)
        actor.post(prompt("No, leave it alone"), output)
        first + output.take(1)
      end

      assert_equal(
        [
          [question("delete"), [:answer, "I did neither."]],
          [answer(:refused), answer(:overtaken)],
          "No, leave it alone",
          []
        ],
        [lines, results(provider), ConversationFolder.texts(provider.calls.last.fetch(:messages)).last, called]
      )
    end

    it "allows the call with the caption of a photo, which the model sees in the same turn" do
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "Deleted."})
      photo = prompt("yes [photo]", said: "yes", attachments: [Attachments.photo("receipt")])
      with_actor do |actor|
        actor.post(prompt("Delete it"), output)
        output.take(1)
        actor.post(photo, output)
        2.times { output.wait_until_finished }
      end

      assert_equal(
        [["delete ran"], "yes [photo]", 2, ["GIF89a of receipt"]],
        [
          results(provider),
          ConversationFolder.texts(provider.calls.last.fetch(:messages)).last,
          provider.calls.size,
          folder.entries.grep(Riffer::Rig::Stores::MessageEntry).flat_map { |entry|
            entry.message.fetch(:attachments, []).map { |kept| folder.media.read(kept.fetch(:sha256)) }
          }
        ]
      )
    end

    it "takes a spoken yes for a no, and says so in the same turn" do
      endpoint = SpeechEndpoint.new(SpeechEndpoint.text("Yes."))
      speech = Lyre::Config::Speech.new(url: endpoint.url, key: nil, model: "whisper", timeout: 30)
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "I kept it."})
      voice = Attachments.photo(kind: "voice").with(media_type: "audio/ogg")
      lines = with_actor(speech:) do |actor|
        actor.post(prompt("Delete it"), output)
        output.take(1)
        actor.post(prompt("[voice message]", said: "", attachments: [voice]), output)
        2.times { output.wait_until_finished }
        output.rest.map(&:last)
      end

      assert_equal(
        [["Heard: \"Yes.\"", Lyre::Actor::ONLY_WRITTEN, "I kept it."], [answer(:refused)], []],
        [lines, results(provider), called]
      )
    ensure
      endpoint.stop
    end

    it "takes a yes from before the question for a normal message" do
      actor = nil
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "I kept it."})
      early = RecordedOutput.new
      early.define_singleton_method(:notice) do |line, &delivered|
        actor.post(OwnerPrompt.build("yes"), self)
        super(line, &delivered)
      end

      with_actor do |opened|
        actor = opened
        actor.post(prompt("Delete it"), early)
        early.take(1)
        actor.post(prompt("No"), early)
        early.take(1)
      end

      assert_equal([[answer(:refused)], []], [results(provider), called])
    end

    describe "while a reminder is due" do
      def remind_during_the_question(*words)
        with_actor do |actor|
          actor.post(prompt("Delete it"), output)
          asked = output.take(1)
          actor.say("Call the garage.", output, job: "garage")
          reminded = output.take(1)
          words.each_with_index do |word, index|
            actor.post(prompt(word), output)
            output.take(1) if index < words.size - 1
          end

          asked + reminded + output.take(1)
        end
      end

      it "writes it at once, and a yes after it still allows the call" do
        provider = ScriptedProvider.answer_with(calling("delete"), {content: "Deleted."}, {content: "Fine."})
        lines = remind_during_the_question("yes")
        with_actor do |actor|
          actor.post(prompt("Thanks"), output)
          output.take(1)
        end

        assert_equal(
          [
            [question("delete"), [:notice, "Call the garage."], [:answer, "Deleted."]],
            ["delete"],
            [
              ["user", "Delete it"],
              ["assistant", ""],
              ["tool", "delete ran"],
              ["assistant", "Deleted.\n\nCall the garage."],
              %w[user Thanks]
            ]
          ],
          [lines, called, conversation_in(provider.calls.last)]
        )
      end

      it "leaves a history that the model can go on from when the turn is stopped" do
        provider = ScriptedProvider.answer_with(calling("delete"), {content: "Fine."})
        remind_during_the_question("stop", "Thanks")

        assert_equal(
          [
            ["user", "Delete it"],
            ["assistant", ""],
            ["tool", "The call was cancelled."],
            ["assistant", "Call the garage."],
            %w[user Thanks]
          ],
          conversation_in(provider.calls.last)
        )
      end
    end

    it "is not answered by a job, which waits for its turn" do
      ScriptedProvider.answer_with(calling("delete"), {content: "Deleted."}, {content: "Rain."})
      with_actor do |actor|
        actor.post(prompt("Delete it"), output)
        output.take(1)
        actor.post(prompt("yes", source: "job"), output)
        actor.post(prompt("yes"), output)
        output.take(2)
      end

      assert_equal([["delete"], ["yes", "Rain."]], [called, folder.said.last(2)])
    end

    it "asks nobody in the turn of a job" do
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "I could not."})
      with_actor do |actor|
        actor.post(prompt("Clean up", source: "job"), output)
        output.take(1)
      end

      assert_equal([[answer(:unattended)], [], []], [results(provider), output.rest, called])
    end

    it "asks nothing more after a stop" do
      ScriptedProvider.answer_with(calling("delete", "send"), {content: "Done."})
      lines = with_actor do |actor|
        actor.post(prompt("Do both"), output)
        output.take(1)
        actor.post(prompt("stop"), output)
        output.take(1)
      end

      assert_equal([[[:notice, "Stopped."]], [], []], [lines, output.rest, called])
    end

    it "asks again on retry" do
      ScriptedProvider.follow(
        calling("delete"),
        Riffer::Error.new("overloaded"),
        calling("delete"),
        {content: "Deleted again."}
      )
      lines = with_actor do |actor|
        actor.post(prompt("Delete it"), output)
        output.take(1)
        actor.post(prompt("yes"), output)
        output.take(1)
        actor.post(prompt("retry"), output)
        asked = output.take(1)
        actor.post(prompt("yes"), output)
        asked + output.take(1)
      end

      assert_equal([[question("delete"), [:answer, "Deleted again."]], %w[delete delete]], [lines, called])
    end

    it "ends the wait when it closes, runs nothing and leaves the message unfinished" do
      ScriptedProvider.answer_with(calling("delete", "send"), {content: "Done."})
      seconds = Lyre::CLI::Ask::CLOCK
      began = nil
      with_actor do |actor|
        actor.post(prompt("Do both"), output)
        output.take(1)
        began = seconds.call
      end

      assert_equal(
        [true, [], 0, []],
        [seconds.call - began < Lyre::Actor::CLOSE_SECONDS, output.rest, output.finished, called]
      )
    end

    it "ends the wait when no more messages can come, and lets the model answer" do
      provider = ScriptedProvider.answer_with(calling("delete"), {content: "I could not."})
      with_actor do |actor|
        actor.post(prompt("Delete it"), output)
        output.take(1)
        actor.finish
      end

      assert_equal(
        [[answer(:unattended)], [[:answer, "I could not."]], []],
        [results(provider), output.rest, called]
      )
    end

    describe "without an answer in time" do
      let(:settings) { {"approvals" => {"timeout" => 0.2}} }

      def unanswered(name) = [:notice, "I got no answer, so I did not run `server__#{name}`."]

      it "says what it did not run, and asks nothing more in that turn" do
        provider = ScriptedProvider.answer_with(calling("delete", "send"), {content: "I did neither."})
        with_actor do |actor|
          actor.post(prompt("Do both"), output)
          output.wait_until_finished
        end

        assert_equal(
          [
            [question("delete"), unanswered("delete"), unanswered("send"), [:answer, "I did neither."]],
            [answer(:timed_out)] * 2,
            []
          ],
          [output.rest, results(provider), called]
        )
      end

      it "asks again once the owner wrote something" do
        actor = nil
        provider = ScriptedProvider.answer_with(calling("delete"), calling("send"), {content: "I did neither."})
        output.define_singleton_method(:notice) do |line, &delivered|
          if line.start_with?("I got no answer, so I did not run `server__d")
            actor.post(
              OwnerPrompt.build("Here I am"),
              self
            )
          end

          super(line, &delivered)
        end

        with_actor do |opened|
          actor = opened
          actor.post(prompt("Do both"), output)
          output.wait_until_finished
        end

        assert_equal(
          [[question("delete"), unanswered("delete"), question("send"), unanswered("send")], 3],
          [output.rest.first(4), provider.calls.size]
        )
      end
    end
  end

  describe "#tell" do
    it "writes the line and finishes its message" do
      with_actor do |actor|
        actor.tell("I was away.", output)
        output.take(1)
      end

      assert_equal(1, output.finished)
    end
  end

  describe "#say" do
    it "writes the text after the running answer, saves it and finishes it" do
      answer_when_told_to_go_on("One.")
      lines = with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.say("Call.", output, job: "garage")
        go_on << true
        output.take(2)
      end

      assert_equal(
        [[[:answer, "Let me see. One."], [:notice, "Call."]], 2, ["First", "One.", "Call."]],
        [lines, output.finished, folder.said]
      )
    end
  end

  describe "#resume" do
    it "says once that a turn was interrupted and runs it again with all its messages on retry" do
      ScriptedProvider.answer_with({content: "One."})
      lines = with_actor do |actor|
        actor.resume([prompt("First"), prompt("Second")], [output, output])
        actor.post(prompt("retry"), output)
        output.take(2)
      end

      assert_equal(
        [[[:notice, Lyre::Actor::INTERRUPTED], [:answer, "One."]], %w[First Second], 3],
        [lines, output.prompts.map(&:text), output.finished]
      )
    end
  end

  describe "#stop" do
    it "says that there is nothing to stop" do
      ScriptedProvider.answer_with({content: "One."})

      assert_equal([false, []], [with_actor { |actor| actor.stop(output) }, output.rest])
    end

    it "stops the turn and drops the waiting messages, and says so once" do
      answer_when_told_to_go_on("One.")
      stopped = with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        Array.new(2) { actor.stop(output) }.tap { output.take(1) }
      end

      assert_equal([[true, false], [[:notice, "Stopped. 1 waiting message was dropped."]]], [stopped, output.rest])
    end
  end

  describe "#finish" do
    it "answers the waiting messages" do
      answer_when_told_to_go_on("One.", "Two.")
      with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        2.times { go_on << true }
        actor.finish
      end

      assert_equal(
        [%w[First One. Second Two.], [[:answer, "Let me see. One."], [:answer, "Let me see. Two."]]],
        [folder.said, output.rest]
      )
    end

    it "takes no more messages" do
      ScriptedProvider.answer_with({content: "One."})

      assert_raises_with_message(ClosedQueueError, "the conversation is closed") do
        with_actor do |actor|
          actor.finish
          actor.post(prompt("First"), output)
        end
      end
    end
  end

  describe "#close" do
    it "waits for the running turn and leaves the waiting messages unfinished" do
      answer_when_told_to_go_on("One.")
      with_actor do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
        actor.post(prompt("Second"), output)
        closing = Thread.new { actor.close }
        sleep(0.01) until closing.stop?
        go_on << true
        closing.join
      end

      assert_equal([[[:answer, "Let me see. One."]], 1], [output.rest, output.finished])
    end

    it "cancels a turn that takes too long and leaves its message unfinished" do
      answer_when_told_to_go_on("One.")
      with_actor(close_seconds: 0.2) do |actor|
        actor.post(prompt("First"), output)
        wait_until_begun
      end

      assert_equal([[[:text, "Let me see."]], 0], [output.rest, output.finished])
    end

    it "gives up on a turn that can't be cancelled" do
      ScriptedProvider.answer_with({content: "One."})
      stuck = blocked_output
      with_actor(close_seconds: 0.2, cancel_seconds: 0.2) do |actor|
        actor.post(prompt("First"), stuck)
        wait_until_begun
      end

      assert_equal([[:text, ""]], stuck.rest)
    end
  end
end
