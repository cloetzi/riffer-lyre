# frozen_string_literal: true

require "test_helper"
require "learning"
require "stringio"
require "support/scripted_provider"

describe Learning::Rehearsal do
  let(:clock) { Learning::Clock.new }

  after { ScriptedProvider.unregister }

  def conversation(written) = Learning.conversation("test", {"shows" => "", "checks" => {}, **written})

  def rehearsal
    settings = {"model" => "scripted/model", "mcp" => {"servers" => {"own" => {"url" => "https://own.example"}}}}
    Learning::Rehearsal.new(settings, env: ScriptedProvider::ENVIRONMENT, clock:, err: StringIO.new)
  end

  def rehearse(written, &) = rehearsal.call(conversation(written), &)

  def remember(quote, text)
    {name: "remember", arguments: {action: "add", file: "USER.md", quote:, text:}}
  end

  describe "#run" do
    it "is broken when the model gave no answer" do
      ScriptedProvider.fail_after("", Riffer::Error.new("down"))
      chats = [{"at" => "2027-01-04 09:00", "says" => ["Hi"]}]

      assert_match(/\AThe answer failed/, rehearsal.run(conversation({"chats" => chats})) { nil }.broken)
    end
  end

  describe "#call" do
    it "gives what was said and called after each message" do
      ScriptedProvider.answer_with(
        {tool_calls: [{name: "home__read_page", arguments: {url: "https://a.example"}}]},
        {content: "It is about owls."},
        {content: "You're welcome."}
      )
      chats = [{"at" => "2027-01-04 09:00", "says" => ["Read it.", "Thanks!"]}]

      texts = rehearse({"answers" => {"read_page" => "Owls."}, "chats" => chats}) { |result|
        ["calls 1", "calls 2", "answer 1", "answer 2"].map { |place| result.text(place) }
      }

      assert_equal(
        ["home__read_page {\"url\":\"https://a.example\"}", "", "It is about owls.", "You're welcome."],
        texts
      )
    end

    it "waits until the chat before is reviewed, and gives what was noted" do
      ScriptedProvider.answer_with(
        {content: "Try a lentil soup."},
        {content: "Good."},
        {tool_calls: [remember("I don't eat meat", "Eats no meat")]},
        {content: "Done."},
        {content: "Hello again."}
      )
      chats = [
        {"at" => "2027-01-04 09:00", "says" => ["I don't eat meat.", "Thanks!"]},
        {"at" => "2027-01-07 09:00", "says" => ["Hi"]}
      ]

      found = rehearse({"chats" => chats}) { |result|
        ["USER.md", "answer 3", "told 3"].map { |place|
          result.text(place)
        }
      }

      assert_equal(["Eats no meat", "Hello again.", "Noted: Eats no meat"], found)
    end

    it "gives the next times of a reminder, counted from the time of the chat" do
      reminder = {action: "add", when: "every day 20:00", what: "Water the orchids.", quote: "Remind me every evening"}
      ScriptedProvider.answer_with({tool_calls: [{name: "reminders", arguments: reminder}]}, {content: "I will."})
      chats = [{"at" => "2027-01-09 10:00", "says" => ["Remind me every evening."]}]

      runs = rehearse({"chats" => chats}) { |result| result.runs(2) }

      assert_equal([[Time.new(2027, 1, 9, 20, 0, 0, "+01:00"), Time.new(2027, 1, 10, 20, 0, 0, "+01:00")]], runs)
    end
  end
end
