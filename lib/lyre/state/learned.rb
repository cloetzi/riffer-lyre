# frozen_string_literal: true

class Lyre::State::Learned
  USER = "memory/USER.md"
  MEMORY = "memory/MEMORY.md"
  MEMORY_FILES = [USER, MEMORY].freeze
  JOBS = "jobs.yml"
  LISTS = [*MEMORY_FILES, JOBS].freeze
  NAMED_FILES = %r{\A(?:episodes/[\w-]+\.md|(?:skills|offers)/[\w-]+/SKILL\.md)\z}
  SKILL_FILE = %r{\Askills/([\w-]+)/}
  OFFER_FILE = %r{\Aoffers/([\w-]+)/}
  OWNER = "owner"
  FRACTION_DIGITS = 3

  def self.note(episode) = "episodes/#{episode}.md"

  def self.episode_of(file) = file[%r{\Aepisodes/(.+)\.md\z}, 1]

  def self.skill(name) = "skills/#{name}/SKILL.md"

  def self.offer(name) = "offers/#{name}/SKILL.md"

  def initialize(dir, writes, clock:)
    @files = Files.new(dir)
    @writes = writes
    @clock = clock
    freeze
  end

  def files = LISTS + @files.names.grep(NAMED_FILES).sort

  def skill_names = files.filter_map { |file| file[SKILL_FILE, 1] }

  def entries(file)
    @writes.alone do
      notice([file])
      saved_entries(file)
    end
  end

  def changes
    @writes.alone do
      @files.finish
      @files.changes
    end
  end

  def change(edits, source:, episode:, max_chars:)
    unknown = edits.map(&:file).reject { |file| LISTS.include?(file) || NAMED_FILES.match?(file) }
    return Refused.new(reason: "#{unknown.first} is not a file for what Lyre learned") if unknown.any?

    @writes.alone do
      notice(edits.map(&:file).uniq)
      make(edits.map { |edit| Entries.tidy(edit) }, source:, episode:, undoes: nil, max_chars:)
    end
  end

  def undo(id, source:)
    @writes.alone do
      @files.finish
      undone = @files.changes.select { |change| change.id == id }.flat_map(&:edits)
      notice(undone.map(&:file).uniq)
      reason = Undo.refusal(@files.changes, id)
      next Refused.new(reason:) if reason

      make(Undo.edits(undone), source:, episode: nil, undoes: id, max_chars: nil)
    end
  end

  private

  def saved_entries(file) = Entries.parse(file, @files.read(file))

  def notice(files)
    @files.finish
    files.each do |file|
      content = @files.read(file)
      known = @files.known(file)
      next if content == known

      edits = Entries.differences(file, Entries.parse(file, known), Entries.parse(file, content))
      @files.save({file => content}, build(edits, source: OWNER, episode: nil, undoes: nil))
    end
  end

  def make(edits, source:, episode:, undoes:, max_chars:)
    before = edits.map(&:file).uniq.to_h { |file| [file, saved_entries(file)] }
    after = Entries.apply_all(before, edits, max_chars:)
    return after if after.is_a?(Refused)

    change = build(edits, source:, episode:, undoes:)
    @files.save(after.to_h { |file, entries| [file, Entries.render(file, entries)] }, change)
    change
  end

  def build(edits, source:, episode:, undoes:)
    id = @files.changes.map(&:id).last.to_i + 1
    at = @clock.call.getutc.iso8601(FRACTION_DIGITS)
    Change.new(id:, at:, source:, episode:, undoes:, edits:)
  end
end
