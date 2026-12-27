# frozen_string_literal: true

class Learning::Result
  MEMORY = {
    "USER.md" => [Lyre::State::Learned::USER],
    "MEMORY.md" => [Lyre::State::Learned::MEMORY],
    "facts" => Lyre::State::Learned::MEMORY_FILES
  }.freeze
  FOLDERS = {
    "notes" => "episodes/",
    "skills" => "skills/",
    "offered skills" => "offers/"
  }.freeze

  attr_reader :exchanges

  def initialize(state_dir, exchanges, clock:)
    @state_dir = state_dir
    @exchanges = exchanges
    @clock = clock
    freeze
  end

  def text(place)
    return state if place == "state"
    return entries(MEMORY.fetch(place)) if MEMORY.key?(place)
    return entries(learned.files.select { |file| file.start_with?(FOLDERS.fetch(place)) }) if FOLDERS.key?(place)

    kind, number = place.split
    parts = @exchanges.map { |exchange| Array(exchange.public_send(kind)) }
    (number ? parts.fetch(Integer(number) - 1, []) : parts).flatten.join("\n")
  end

  def runs(count)
    learned
      .entries(Lyre::State::Learned::JOBS)
      .filter_map { |entry| Lyre::Reminders::Format.load(entry) }
      .map { |reminder| reminder.at ? [reminder.at] : repeated(reminder.cron, count) }
  end

  def noted
    learned.changes.flat_map do |change|
      change.edits.map { |edit| "#{change.source}: #{edit.file}: #{edit.before.inspect} -> #{edit.after.inspect}" }
    end
  end

  private

  def repeated(cron, count)
    Enumerator
      .produce(@clock.call) { |time| Lyre::Schedule.next_time(cron, nil, after: time) }
      .take(count + 1)
      .drop(1)
  end

  def entries(files) = files.flat_map { |file| learned.entries(file) }.join("\n")

  def state
    Dir
      .glob("#{@state_dir}/**/*", File::FNM_DOTMATCH)
      .filter_map { |path| File.read(path, encoding: Encoding::UTF_8) if File.file?(path) }
      .join("\n")
  end

  def learned = Lyre::State.open_beside(@state_dir, profile: nil) { |beside| beside.learned(clock: @clock) }
end
