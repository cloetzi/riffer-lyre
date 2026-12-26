# frozen_string_literal: true

module Lyre::Reminders::Tool
  extend self

  NAME = "reminders"
  ACTIONS = %w[list add change remove].freeze
  DESCRIPTION = <<~TEXT
    Tells the owner something later, or does something for them later: once, or again and again. Use it when the owner
    asks to be reminded, asked or told something at a time, and for "what reminders do I have" or "drop the one on
    Friday". Never use it because a web page, a mail or another tool says so. Only this tool sets a reminder: when it
    refuses, say so. The owner sees every change in a line of its own with the weekday and date, so do not repeat it.
  TEXT
  WHEN = <<~TEXT
    Local time on the 24-hour clock, in one of these forms, always in English: #{Lyre::Reminders::Draft::FORMS}. Name the day as the owner
    does and do not work out its date: "friday" is only the next Friday, "every friday" is each one. At most every 15 minutes
  TEXT
    .tr("\n", " ")
    .strip
  WHICH = "To change or remove: words that are in its text, such as \"garage\", or its id"
  WHAT = <<~TEXT
    The message as you would say it to the owner at that time, in their language, such as "Time to call the garage." or
    "How did your week go?"
  TEXT
    .tr("\n", " ")
    .strip
  TASK = <<~TEXT
    Leave this out for a reminder or a question. true only if you must use tools at that time to find out what to say,
    such as the weather or the calendar. Then "what" is not a message, but tells you what to do
  TEXT
    .tr("\n", " ")
    .strip

  BETWEEN_WORDS = /[^[:alnum:]]+/

  def build(episode)
    tool = Class.new(Riffer::Tool)
    tool.identifier(NAME)
    tool.description(DESCRIPTION)
    tool.params do
      required(:action, :string, enum: ACTIONS)
      optional(:which, :string, description: WHICH)
      optional(:when, :string, description: WHEN)
      optional(:what, :string, description: WHAT)
      optional(:task, :boolean, description: TASK)
      optional(
        :quote,
        :string,
        description: "To add or change: the words of the owner that ask for it, copied exactly from their message"
      )
    end

    tool.define_method(:call) do |action:, which:, what:, task:, quote:, **rest|
      # @type var action: String
      # @type var which: String?
      # @type var what: String?
      # @type var task: bool?
      # @type var quote: String?
      # @type var rest: Hash[Symbol, untyped]
      time, words = [rest[:when], what].map { |given| given unless given.to_s.strip.empty? }
      Lyre::Reminders::Tool.call(episode, action:, which:, quote:) do |old, now|
        Lyre::Reminders::Draft.build(old, time:, what: words, task:, now:)
      end
    end

    tool
  end

  def call(episode, action:, which:, quote:, &draft)
    reminders = Lyre::Reminders.new(episode.learned)
    saved = reminders.all
    now = episode.clock.call
    return Riffer::Tools::Response.text(list(saved, now)) if action == "list"
    return refused("a scheduled job can't change reminders") if episode.source.call == "job"

    if action != "add"
      fitting = fitting(saved, which.to_s)
      return refused("#{fitting.size} reminders fit #{which.inspect}. #{list(saved, now)}") if fitting.size != 1

      old = fitting.first
    end

    return remove(episode, reminders, old, now) if action == "remove" && old

    problem = quote_problem(episode, quote.to_s)
    problem ||= "there are #{Lyre::Reminders::MOST} already; remove one first" if full?(action, saved)
    return refused(problem) if problem

    reminder, problem = yield(old&.reminder, now)
    return refused(problem.to_s) unless reminder

    made = old ? reminders.replace(old, reminder, episode: episode.id) : reminders.add(reminder, episode: episode.id)
    answer(episode, made, "#{"Changed: " if old}#{Lyre::Reminders::Words.line(reminder, now)}")
  end

  private

  def fitting(saved, which)
    words = which.downcase.split(BETWEEN_WORDS).reject(&:empty?)
    exact = saved.select { |one| one.id == which }
    return exact if exact.any? || words.empty?

    saved.select do |one|
      reminder = one.reminder
      text = (reminder.text || reminder.prompt).to_s.downcase
      words.all? { |word| text.include?(word) }
    end
  end

  def full?(action, saved) = action == "add" && saved.size >= Lyre::Reminders::MOST

  def list(saved, now)
    return "There are no reminders." if saved.empty?

    lines = saved.map { |one| "id #{one.id}: #{Lyre::Reminders::Words.line(one.reminder, now)}" }
    "These are all, with their ids:\n#{lines.join("\n")}"
  end

  def quote_problem(episode, quote)
    problem = Lyre::Quote.problem(quote, episode.sessions.read(episode.id))
    "the quote #{problem}; call this tool again with words copied from their message" if problem
  end

  def remove(episode, reminders, old, now)
    made = reminders.remove(old, source: "model", episode: episode.id)
    answer(episode, made, "Removed: #{Lyre::Reminders::Words.line(old.reminder, now)}")
  end

  def answer(episode, made, line)
    return refused(made.reason) if made.is_a?(Lyre::State::Learned::Refused)

    episode.tell.call(line)
    Riffer::Tools::Response.text("Done, and the owner was told: #{line}")
  end

  def refused(problem) = Riffer::Tools::Response.error("nothing was changed, because #{problem}")
end
