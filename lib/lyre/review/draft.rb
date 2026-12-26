# frozen_string_literal: true

class Lyre::Review::Draft
  UNSAVED = 0

  # @dynamic note, proposed
  attr_reader :note, :proposed

  def initialize(learned, episode)
    @learned = learned
    @episode = episode
    # @type var files: Hash[String, Array[String]]
    files = {}
    @files = files
    @remembered = []
    @shown = []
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

  def skill_names = @learned.skill_names

  def show_skill(name)
    return if @shown.include?(name)

    @shown += [name]
    @learned.entries(Lyre::State::Learned.skill(name)).first
  end

  def propose_skill(name, file, text)
    @proposed = name
    @skill = Lyre::State::Learned::Edit.new(file:, before: @learned.entries(file).first, after: text)
  end

  def edits
    note = @note
    written = Lyre::State::Learned::Edit.new(file: Lyre::State::Learned.note(@episode), before: nil, after: note)
    skill = @skill unless @skill&.before == @skill&.after
    [*@remembered, skill, (written if note)].compact
  end
end
