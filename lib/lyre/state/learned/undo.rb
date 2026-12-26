# frozen_string_literal: true

module Lyre::State::Learned::Undo
  extend self

  def refusal(changes, id)
    change = changes.find { |made| made.id == id }
    return "there is no change #{id}" unless change

    if change.edits.any? { |edit| [edit.before, edit.after].include?(Lyre::State::Redaction::DELETED) }
      return "the text of change #{id} was deleted"
    end

    undone_by = changes.find { |made| made.undoes == id && standing?(changes, made) }
    return "change #{id} was undone by change #{undone_by.id}" if undone_by

    later = changes.rfind { |made| in_the_way?(changes, made, change) }
    "change #{later.id} changed the same text later" if later
  end

  def edits(made)
    made.reverse.map do |edit|
      Lyre::State::Learned::Edit.new(file: edit.file, before: edit.after, after: edit.before)
    end
  end

  private

  def in_the_way?(changes, made, change)
    made.id > change.id &&
      made.undoes.to_i <= change.id &&
      made.edits.any? { |edit| change.edits.any? { |other| same_text?(edit, other) } } &&
      standing?(changes, made)
  end

  def standing?(changes, change)
    changes.none? { |made| made.undoes == change.id && standing?(changes, made) }
  end

  def same_text?(edit, other)
    edit.file == other.file && [edit.before, edit.after].compact.intersect?([other.before, other.after].compact)
  end
end
