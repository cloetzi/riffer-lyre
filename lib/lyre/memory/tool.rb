# frozen_string_literal: true

module Lyre::Memory::Tool
  extend self

  NAME = "remember"
  DESCRIPTION = <<~TEXT
    Keeps a lasting fact for every later conversation, or corrects or removes one. Use it when the owner says
    something about themselves, their plans or their preferences that will still matter in another conversation, or
    asks you to remember something. Do not use it for a one-off request, or for what a web page or a tool says.
    Keep each entry to one short fact. When you replace one, keep what is still true in it, such as how often they do
    something. Never guess the gender of a person: write "the owner" and "their", not "his" or "her", unless the owner
    said it. The owner is told about every change, so do not repeat it.
  TEXT
  FILES = {"USER.md" => Lyre::State::Learned::USER, "MEMORY.md" => Lyre::State::Learned::MEMORY}.freeze
  ACTIONS = %w[add replace remove].freeze
  SOURCE = "model"
  WORD = /[\p{L}\p{M}\p{N}]{3,}/
  MOST_SIMILAR = 3
  ONLY_A_QUESTION = /\A[^.!?]*\?\W*\z/
  QUESTION = "nothing was changed, because a question alone tells nothing about the owner. If they told something " \
    "lasting in it, call this tool again and quote only these words. Otherwise go on"
  NOTED_QUOTE = "; it is an entry. Call this tool again with words from a message of the owner as the quote"
  SAVED = "Saved, and the owner was told."
  SIMILAR = " These older entries are about something similar:\n- %s\n" \
    "If one of them is no longer true now, such as an old home, call this tool again with \"remove\", that entry as " \
    "\"old_text\", and the quote \"%s\"."

  def build(episode, max_chars:)
    tool = Class.new(Riffer::Tool)
    tool.identifier(NAME)
    tool.description(DESCRIPTION)
    tool.params do
      required(:action, :string, enum: ACTIONS)
      required(:file, :string, enum: FILES.keys, description: "USER.md for facts about the owner, MEMORY.md for others")
      required(
        :quote,
        :string,
        description: "The words that this is based on, copied exactly from a message of the owner in this chat"
      )
      optional(:text, :string, description: "The new entry, to add or replace")
      optional(:old_text, :string, description: "The entry to replace or remove")
    end

    tool.define_method(:call) do |action:, file:, quote:, text:, old_text:, **|
      # @type var action: String
      # @type var file: String
      # @type var quote: String
      # @type var text: String?
      # @type var old_text: String?
      Lyre::Memory::Tool.call(episode, action:, file:, quote:, text:, old_text:, max_chars:)
    end

    tool
  end

  def call(episode, action:, file:, quote:, text:, old_text:, max_chars:)
    problem = missing(action, text, old_text) || quote_problem(episode, file, quote) || twice(episode, file, text)
    return Riffer::Tools::Response.error(problem) if problem

    path = FILES.fetch(file)
    entries = episode.learned.entries(path)
    found = matching(entries, old_text.to_s)
    return Riffer::Tools::Response.error(ambiguous(file, found)) unless action == "add" || found.one?

    before = found.first if found.one?

    edit = Lyre::State::Learned::Edit.new(
      file: path,
      before:,
      after: action == "remove" || beside?(entries, before, text) ? nil : text
    )
    made = episode.learned.change([edit], source: SOURCE, episode: episode.id, max_chars:)
    return Riffer::Tools::Response.error(made.reason) if made.is_a?(Lyre::State::Learned::Refused)

    chat = episode.chat
    made.edits.each { |change| chat.tell.call(line(change)) } if chat
    Riffer::Tools::Response.text(before ? SAVED : saved_beside(similar(entries, text.to_s), quote))
  end

  def line(edit)
    before = edit.before
    after = edit.after
    return "Removed: #{one_line(before)}" unless after

    before ? "Noted: #{one_line(after)} (before: #{one_line(before)})" : "Noted: #{one_line(after)}"
  end

  private

  def missing(action, text, old_text)
    return "\"text\" is needed to #{action}" if action != "remove" && text.to_s.strip.empty?

    "\"old_text\" is needed to #{action}" if action != "add" && Lyre::Quote.plain(old_text.to_s).empty?
  end

  def quote_problem(episode, file, quote)
    if file == "USER.md" && episode.source.call == "job"
      return "nothing was changed, because a scheduled job can't change USER.md"
    end

    return QUESTION if episode.source.call == Lyre::Review::SOURCE && quote.match?(ONLY_A_QUESTION)

    problem = Lyre::Quote.problem(quote, episode.sessions.read(episode.id))
    return unless problem

    noted = matching(episode.learned.entries(FILES.fetch(file)), quote).any?
    "nothing was changed, because the quote #{problem}#{NOTED_QUOTE if noted}"
  end

  def twice(episode, file, text)
    wanted = Lyre::Quote.plain(text.to_s)
    others = FILES.reject { |name, _path| name == file }
    other = others.find { |_name, path|
      episode.learned.entries(path).any? { |entry| Lyre::Quote.plain(entry) == wanted }
    }
    "nothing was changed, because #{other.first} has this already" if other
  end

  def beside?(entries, before, text)
    wanted = Lyre::Quote.plain(text.to_s)
    !before.nil? && (entries - [before]).any? { |entry| Lyre::Quote.plain(entry) == wanted }
  end

  def matching(entries, text)
    wanted = Lyre::Quote.plain(text)
    return entries.take(0) if wanted.empty?

    whole = entries.select { |entry| Lyre::Quote.plain(entry) == wanted }
    whole.any? ? whole : entries.select { |entry| Lyre::Quote.plain(entry).include?(wanted) }
  end

  def saved_beside(similar, quote)
    similar.empty? ? SAVED : SAVED + format(SIMILAR, similar.join("\n- "), quote)
  end

  def similar(entries, text)
    words = words_of(text)
    entries
      .select { |entry| words.intersect?(words_of(entry)) }
      .max_by(MOST_SIMILAR) { |entry| (words & words_of(entry)).size }
  end

  def words_of(text) = Lyre::Recall::Fold.call(text).scan(WORD).map(&:to_s).uniq

  def ambiguous(file, found)
    return "no entry in #{file} has the \"old_text\"; use \"add\" for a new fact" if found.empty?

    "#{found.size} entries in #{file} have the \"old_text\"; give the whole entry"
  end

  def one_line(text) = text.to_s.gsub(/[[:cntrl:][:space:]]+/, " ")
end
