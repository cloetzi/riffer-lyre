# frozen_string_literal: true

class Lyre::Review::Draft
  UNSAVED = 0

  # @dynamic note
  attr_reader :note

  def initialize(learned, episode)
    @learned = learned
    @episode = episode
    # @type var files: Hash[String, Array[String]]
    files = {}
    @files = files
    @remembered = []
  end

  def entries(file) = @files.fetch(file) { @learned.entries(file) }

  def change(edits, source:, episode:, max_chars:)
    tidied = edits.map { |edit| Lyre::State::Learned::Entries.tidy(edit) }
    before = tidied.map(&:file).uniq.to_h { |file| [file, entries(file)] }
    after = Lyre::State::Learned::Entries.apply_all(before, tidied, max_chars:)
    return after if after.is_a?(Lyre::State::Learned::Refused)

    @files = {**@files, **after}
    @remembered += tidied
    Lyre::State::Learned::Change.new(id: UNSAVED, at: "", source:, episode:, undoes: nil, edits: tidied)
  end

  def write_note(text)
    @note = text
  end

  def edits
    note = @note
    return @remembered unless note

    [*@remembered, Lyre::State::Learned::Edit.new(file: Lyre::State::Learned.note(@episode), before: nil, after: note)]
  end
end
