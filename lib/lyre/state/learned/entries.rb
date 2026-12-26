# frozen_string_literal: true

module Lyre::State::Learned::Entries
  extend self

  BLANK_LINES = /\n\s*\n/
  ITEM = /^(?=- )/

  def parse(file, content)
    split(file, content).map(&:strip).reject(&:empty?).uniq
  end

  def render(file, entries)
    if entries.empty?
      ""
    else
      "#{entries.join(file == Lyre::State::Learned::JOBS ? "\n" : "\n\n")}\n"
    end
  end

  def differences(file, before, after)
    removed = before - after
    added = after - before
    Array.new([removed.size, added.size].max) do |index|
      Lyre::State::Learned::Edit.new(file:, before: removed[index], after: added[index])
    end
  end

  def tidy(edit)
    text = edit.after&.scrub&.strip
    Lyre::State::Learned::Edit.new(
      file: edit.file,
      before: edit.before,
      after: text && memory?(edit.file) ? text.gsub(BLANK_LINES, "\n") : text
    )
  end

  def apply(entries, edit)
    file = edit.file
    before = edit.before
    after = edit.after
    return refuse("the text for #{file} is empty") if after == ""
    return refuse("#{file} has this text already") if after && known?(file, entries, before, after)

    unless before
      return refuse("#{file} has another text already") if entries.any? && !Lyre::State::Learned::LISTS.include?(file)

      return [*entries, after].compact
    end

    index = entries.index(before)
    return refuse("#{file} does not have the text to change") unless index

    [*entries.take(index), after, *entries.drop(index + 1)].compact
  end

  def apply_all(files, edits, max_chars:)
    after = edits.reduce(files) do |changed, edit|
      entries = apply(changed.fetch(edit.file), edit)
      return entries if entries.is_a?(Lyre::State::Learned::Refused)

      {**changed, edit.file => entries}
    end

    too_long = files.filter_map { |file, entries| over_limit(file, entries, after.fetch(file), max_chars) }
    too_long.first || after
  end

  def over_limit(file, before, after, max_chars)
    return unless max_chars && memory?(file)

    size = render(file, before).length
    wanted = render(file, after).length
    return if wanted <= max_chars || wanted <= size

    refuse(
      "#{file} would have #{wanted} characters, and may have #{max_chars}; it has #{size} now, " \
        "so shorten or remove something in it first"
    )
  end

  private

  def split(file, content)
    return content.split(ITEM) if file == Lyre::State::Learned::JOBS

    memory?(file) ? content.split(BLANK_LINES) : [content]
  end

  def known?(file, entries, before, after)
    others = entries.reject { |entry| entry == before }
    return true if after == before || others.include?(after)

    memory?(file) && others.any? { |entry| Lyre::Quote.plain(entry) == Lyre::Quote.plain(after) }
  end

  def memory?(file) = Lyre::State::Learned::MEMORY_FILES.include?(file)

  def refuse(reason) = Lyre::State::Learned::Refused.new(reason:)
end
