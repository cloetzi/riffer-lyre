# frozen_string_literal: true

class Learning::Owner
  class NoAnswer < StandardError
  end

  Exchange = Data.define(:said, :answer, :told, :calls)

  FAILED = "The answer failed"
  LONGEST_ANSWER_SECONDS = 900
  LONGEST_REVIEW_SECONDS = 1500
  PAUSE_SECONDS = 0.2

  attr_reader :exchanges

  def initialize(sessions)
    @sessions = sessions
    @exchanges = []
    @finished = Queue.new
    @lines = []
    listen
  end

  def says(lines)
    @lines = lines
  end

  def each_line(**)
    wait_for_reviews
    @lines.each do |line|
      seen = calls.size
      yield(line)
      raise NoAnswer, "no answer to #{line.inspect}" unless @finished.pop(timeout: LONGEST_ANSWER_SECONDS)

      failure = @told.find { |told| told.start_with?(FAILED) }
      raise NoAnswer, failure if failure

      @exchanges << Exchange.new(said: line, answer: @answer.strip, told: @told, calls: calls.drop(seen))
      listen
    end
  end

  def during_turn(_prompts) = yield

  def join(_prompt) = nil

  def text(piece) = @answer << piece

  def end_text = @answer << "\n"

  def end_answer = end_text

  def notice(line)
    @told += [line]
    yield if block_given?
  end

  def last_notice(line) = notice(line)

  def done = @finished << true

  private

  def listen
    @answer = +""
    @told = []
  end

  def wait_for_reviews
    last = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LONGEST_REVIEW_SECONDS
    until all_reviewed?
      raise NoAnswer, "no review" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > last

      sleep(PAUSE_SECONDS)
    end
  end

  def all_reviewed?
    saved.all? { |entries| entries.any?(Lyre::State::Review) }
  end

  def saved = @sessions.newest_first(except: "").to_a.reverse

  def calls
    saved
      .flat_map { |entries| Lyre::State::Transcript.messages_in(entries).map(&:message) }
      .reject { |message| message[:carried] || message[:role] != "assistant" }
      .flat_map { |message| Riffer::Messages::Base.from_hash(message).tool_calls }
      .map { |call| "#{call.name} #{call.arguments}" }
  end
end
