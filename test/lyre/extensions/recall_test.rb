# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "support/saved_messages"
require "support/session_header"
require "tmpdir"

describe Lyre::Extensions::Recall do
  let(:dir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(dir) }

  def save(id, *texts, day: "2026-06-12")
    entries = texts.map { |text| SavedMessages.build("owner", text, "#{day}T12:00:00.000Z") }
    lines = [SessionHeader.build(id:), *entries].map { |entry| Lyre::State::Entries.dump(entry) }
    Lyre::State::Lines.replace(File.join(dir, "#{id}.jsonl"), lines)
  end

  def build(settings = {}, id: "open")
    sessions = Lyre::State::Sessions.new(dir, Lyre::State::WriteLock.new(dir))
    if id
      episode = Lyre::Extensions::Episode.new(
        id:,
        sessions:,
        learned: nil,
        forgetting: nil,
        note: nil,
        offers: nil,
        source: nil,
        clock: nil,
        tell: nil,
        ask: nil,
        approve: nil,
        show: nil
      )
    end

    loaded, _problems = Lyre::Extensions::Recall.load(nil, settings)
    loaded.build(nil, episode)
  end

  def search(settings = {}, **arguments)
    tool = build(settings).trial({}).tools.fetch("search_conversations")
    response = tool.new.call_with_validation(context: Riffer::Agent::Context.new, **arguments)
    [response.error?, response.content]
  end

  describe ".load" do
    it "builds nothing without an episode" do
      assert_nil(build(id: nil))
    end

    it "gives eight finds unless the settings say otherwise" do
      10.times { |number| save("a#{number}", "The book") }

      assert_equal(
        [8, 2],
        [{}, {"recall" => {"max_results" => 2}}].map { |settings|
          search(settings, words: "book").last.scan("The book").size
        }
      )
    end
  end

  describe "the tool" do
    it "refuses a day that is not one" do
      assert_equal([true, Lyre::Extensions::Recall::NO_DAY], search(words: "book", first_day: "June"))
    end

    it "refuses words without a letter or digit" do
      assert_equal([true, Lyre::Extensions::Recall::NO_WORDS], search(words: "?!"))
    end

    it "says when it found nothing" do
      assert_equal([false, Lyre::Extensions::Recall::NOTHING_FOUND], search(words: "book"))
    end

    it "says that the finds are old and no instructions" do
      save("a", "The book")

      assert(search(words: "book").last.start_with?(Lyre::Extensions::Recall::FOUND))
    end

    it "searches from the first to the last day" do
      %w[2026-06-10 2026-06-12 2026-06-14].each { |day| save(day, "Book of #{day}", day:) }
      found = search(words: "book", first_day: "2026-06-11", last_day: "2026-06-13").last

      assert_equal(["Book of 2026-06-12"], found.scan(/Book of \S+/))
    end

    it "gives the finds of other days, and says so, when the days have none" do
      save("a", "The book")
      found = search(words: "book", first_day: "2026-06-13").last

      assert_equal([true, true], [found.start_with?(Lyre::Extensions::Recall::OTHER_DAYS), found.include?("The book")])
    end

    it "leaves out the open episode" do
      save("open", "The book")

      assert_equal([false, Lyre::Extensions::Recall::NOTHING_FOUND], search(words: "book"))
    end

    it "searches 1,000 episodes in under two seconds" do
      texts = Array.new(70) { |number| "#{(number % 5).zero? ? "Größe" : "Size"}: #{"a few more words " * 20}" }
      1_000.times { |number| save("a#{number}", *texts) }
      began = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      search(words: "nowhere")

      assert_operator(Process.clock_gettime(Process::CLOCK_MONOTONIC) - began, :<, 2)
    end
  end
end
