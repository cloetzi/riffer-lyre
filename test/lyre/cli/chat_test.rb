# frozen_string_literal: true

require "test_helper"
require "stringio"
require "support/conversation_folder"
require "support/mcp_test_server"
require "support/profile_folder"
require "support/recorded_output"
require "support/saved_episode"
require "support/scripted_provider"
require "tmpdir"

describe Lyre::CLI::Chat do
  let(:profile) { ProfileFolder.new }
  let(:root) { Dir.mktmpdir }
  let(:state_dir) { File.join(root, "state") }
  let(:begun) { Queue.new }
  let(:running) { [] }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  before { profile.write_settings({"model" => "scripted/model"}) }

  after do
    begun.close
    running.each(&:stop)
    ScriptedProvider.unregister
    profile.remove
    FileUtils.remove_entry(root)
  end

  def chat(input = StringIO.new, dev: true)
    env = ScriptedProvider::ENVIRONMENT
    Lyre::CLI::Chat.call(Lyre::Profile.new(profile.path), state_dir, dev:, input:, out:, err:, env:)
  end

  def fingerprint = "fingerprint #{Lyre::Config.read(Lyre::Profile.new(profile.path)).fingerprint}\n"

  def answer_after_waiting_for_a_tool(answer)
    waits = begun
    server = McpTestServer.modern { |mcp| McpTestServer.define_wait(mcp, waits) }
    running << server
    settings = {"url" => server.url, "insecure_http" => true, "tools" => {"allow" => ["*"]}}
    profile.write_settings({"model" => "scripted/model", "mcp" => {"servers" => {"server" => settings}}})
    ScriptedProvider.answer_with({tool_calls: [{name: "server__wait", arguments: {}}]}, {content: answer})
  end

  def press_ctrl_c = Process.kill("INT", Process.pid)

  def wait_until_begun = begun.pop(timeout: RecordedOutput::WAIT_SECONDS)

  def wait_for_error_output(text)
    deadline = Time.now + RecordedOutput::WAIT_SECONDS
    sleep(0.01) until err.string.include?(text) || Time.now > deadline
  end

  def chat_with_keyboard
    reader, writer = IO.pipe
    keyboard = Thread.new { yield(writer) }
    status = chat(reader)
    keyboard.join
    status
  ensure
    reader.close
    writer.close
  end

  describe ".call" do
    it "refuses a state folder that another Lyre is using and returns 1" do
      status = Lyre::State.open(state_dir, profile: Lyre::Profile.new(profile.path)) { chat }

      assert_equal([1, "#{state_dir}: another Lyre is using the state folder\n"], [status, err.string])
    end

    it "refuses a profile that Lyre can write to unless told otherwise and returns 1" do
      assert_equal([1, "#{Lyre::Config::ReadOnly.problem(profile.path)}\n"], [chat(dev: false), err.string])
    end

    it "answers each line that is not blank and returns 0 at the end of the input" do
      ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      status = chat_with_keyboard do |input|
        input.puts("First", " ")
        sleep(0.01) until out.string.include?("One.")
        input.puts("Second")
        input.close
      end

      assert_equal([0, "One. \nTwo. \n", fingerprint], [status, out.string, err.string])
    end

    it "continues the conversation when it starts again" do
      provider = ScriptedProvider.answer_with({content: "One."}, {content: "Two."})
      %W[First\n Second\n].each { |line| chat(StringIO.new(line)) }

      assert_equal(%w[First One. Second], ConversationFolder.texts(provider.calls.last.fetch(:messages)).last(3))
    end

    it "closes a quiet episode while it waits for input" do
      ScriptedProvider.answer_with
      sessions = SavedEpisode.start_in(state_dir)
      chat_with_keyboard do |input|
        SavedEpisode.wait_until_closed(sessions)
        input.close
      end

      assert_equal(["quiet"], SavedEpisode.closings(sessions))
    end

    it "prints why an answer failed to the error output and goes on" do
      ScriptedProvider.fail_after("", Riffer::Error.new("overloaded"))
      status = chat(StringIO.new("First\n"))

      assert_equal(
        [
          0,
          "#{fingerprint}conversation terminal: Riffer::Error\n" \
            "The answer failed: overloaded (send \"retry\" to try again)\n"
        ],
        [status, err.string]
      )
    end

    it "stops the answer on Ctrl-C and leaves on the next one" do
      answer_after_waiting_for_a_tool("Too late.")
      status = chat_with_keyboard do |input|
        input.puts("First")
        wait_until_begun
        press_ctrl_c
        wait_for_error_output("Stopped.")
        press_ctrl_c
      end

      assert_equal([0, "#{fingerprint}Stopped.\n"], [status, err.string])
    end

    it "takes messages after an answer was stopped" do
      answer_after_waiting_for_a_tool("Hello.")
      status = chat_with_keyboard do |input|
        input.puts("First")
        wait_until_begun
        press_ctrl_c
        wait_for_error_output("Stopped.")
        input.puts("Second")
        input.close
      end

      assert_equal([0, "Hello. \n"], [status, out.string])
    end

    it "stops the answer on Ctrl-C after the end of the input and leaves" do
      answer_after_waiting_for_a_tool("Too late.")
      status = chat_with_keyboard do |input|
        input.puts("First")
        input.close
        wait_until_begun
        press_ctrl_c
      end

      assert_equal([0, "#{fingerprint}Stopped.\n"], [status, err.string])
    end

    it "leaves and returns 1 when an error ends the conversation" do
      ScriptedProvider.fail_after("", NotImplementedError.new("First"))
      status = chat_with_keyboard { |input| input.puts("First") }

      assert_equal([1, "#{fingerprint}conversation terminal: ended by NotImplementedError\n"], [status, err.string])
    end

    it "returns 130 when Ctrl-C comes before the chat starts" do
      ScriptedProvider.answer_with({content: "Hello."})
      err.define_singleton_method(:puts) { |*| raise Interrupt }

      assert_equal(130, chat)
    end
  end
end
