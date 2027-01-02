# frozen_string_literal: true

class Lyre::State::Eraser
  UNFINISHED = ".forgetting"
  CHATS = "runtime/sessions/*.jsonl"
  OTHERS = ["runtime/journals/*.jsonl", "learned/*.jsonl", "before-*/**/*.jsonl"].freeze
  LEFTOVERS = ["runtime/{,sessions/,journals/}*.new", "learned/**/*.new", "before-*/**/*.new"].freeze
  UNSENT = "runtime/journals/*.files/*"
  SAID_BY = %w[owner model job].freeze

  Found = Data.define(:quotes, :messages, :facts, :notes, :skills, :reminders, :offers, :days, :untouched)

  def initialize(path, writes)
    @path = path
    @writes = writes
    @learned = Lyre::State::Learned::Files.new(File.join(path, "learned"))
    @last_runs = Lyre::State::LastRuns.new(File.join(path, Lyre::State::LastRuns::FILE), writes)
    freeze
  end

  def find(quotes)
    redaction = Lyre::State::Redaction.new(quotes)
    # @type var untouched: Hash[String, String]
    untouched = {}
    found = paths(CHATS, *OTHERS).flat_map do |path|
      seen = identity(path)
      lines, broken = read(path)
      untouched[path] = seen unless broken || lines.any? { |line| redaction.line(line) != line }
      said(lines, redaction) + offered(lines, redaction)
    end

    offers, messages = found.partition { |line| line.fetch(:type) == "offer" }
    messages = messages.uniq { |line| [line.fetch(:recorded_at), words_of(line.fetch(:message))] }
    offers = offers.uniq { |line| line.values_at(:episode, :name) }

    files = @learned.texts.filter_map { |file, text| file if noted?(redaction, file, text) }
    facts, others = files.partition { |file| Lyre::State::Learned::MEMORY_FILES.include?(file) }
    reminders, others = others.partition { |file| file == Lyre::State::Learned::JOBS }
    notes, skills = others.partition { |file| Lyre::State::Learned.episode_of(file) }
    times = (messages + offers).map { |line| line.fetch(:recorded_at) } + changed_at(redaction)
    Found.new(
      quotes:,
      messages: messages.size,
      facts: facts.size,
      notes: notes.size,
      skills: skills.size,
      reminders: reminders.size,
      offers: offers.size,
      days: times.map { |time| day_of(time) }.uniq.sort,
      untouched:
    )
  end

  def erase(found)
    @writes.alone do
      Lyre::State::Lines.replace(unfinished, [{quotes: found.quotes}])
      run(found.quotes, found.untouched)
    end
  end

  def finish
    return unless File.exist?(unfinished)

    @writes.alone do
      quotes = Lyre::State::Lines.read(unfinished).to_a.flat_map { |saved| saved.fetch(:quotes) }
      run(quotes, {}) if quotes.any?
    end
  end

  def workspaces_left?
    File.exist?(unfinished) && Lyre::State::Lines.read(unfinished).all? { |saved| saved.fetch(:quotes).empty? }
  end

  def workspaces_erased
    @writes.alone { File.delete(unfinished) if workspaces_left? }
  end

  private

  def said(lines, redaction)
    lines.select do |line|
      next false unless line[:type] == "message"

      message = line.fetch(:message)
      SAID_BY.include?(message[:source]) &&
        !message[:carried] &&
        words_of(message).any? { |words|
          redaction.match?(words)
        }
    end
  end

  def offered(lines, redaction)
    lines.select do |line|
      line[:type] == "offer" &&
        line.fetch(:kind) == Lyre::Reminders::Offers::KIND &&
        redaction.match?(line.fetch(:name))
    end
  end

  def noted?(redaction, file, text) = redaction.match?(text) || redaction.file(file) != file

  def words_of(message)
    words = message[:said] || Riffer::Messages::Base.from_hash(message).content
    [words, *message.fetch(:attachments, []).filter_map { |attachment| attachment[:filename] }]
  end

  def changed_at(redaction)
    changes = @learned.changes.select do |change|
      change.edits.flat_map { |edit| [edit.before, edit.after] }.compact.any? { |text| redaction.match?(text) }
    end

    changes.map(&:at)
  end

  def day_of(time)
    local = Time.new(time).localtime
    Time.local(local.year, local.month, local.day)
  end

  def run(quotes, untouched)
    redaction = Lyre::State::Redaction.new(quotes)
    @learned.finish
    noted = @learned.texts.filter_map { |file, text|
      Lyre::State::Learned.episode_of(file) if redaction.match?(text)
    }
    changed = paths(CHATS).filter_map { |path| erase_chat(path, redaction, untouched, noted) }
    paths(*OTHERS).each { |path| erase_lines(path, redaction, untouched) }
    @learned.erase { |file, text| noted?(redaction, file, text) }
    @last_runs.erase { |text| redaction.match?(text) }
    Dir.glob(LEFTOVERS, File::FNM_DOTMATCH, base: @path).each { |name| File.delete(File.join(@path, name)) }
    paths(UNSENT).each { |path| File.delete(path) }
    Lyre::State::Lines.replace(unfinished, [{quotes: []}])
    changed
  end

  def erase_chat(path, redaction, untouched, noted)
    id = File.basename(path, ".jsonl")
    changed = erase_lines(path, redaction, untouched) { |lines| closed(lines) }
    review_again(path) if noted.include?(id)
    id if changed
  end

  def erase_lines(path, redaction, untouched)
    return false if untouched[path] == identity(path)

    lines, broken = read(path)
    cleaned = lines.map { |line| redaction.line(line) }
    changed = cleaned != lines
    cleaned = yield(cleaned) if changed && block_given?
    Lyre::State::Lines.replace(path, cleaned) if changed || broken
    changed
  end

  def closed(lines)
    return lines if lines.any? { |line| line.fetch(:type) == "closing" }

    recorded_at = lines.filter_map { |line| line[:recorded_at] }.last
    [*lines, {type: "closing", reason: "changed", recorded_at:}]
  end

  def review_again(path)
    lines, = read(path)
    Lyre::State::Lines.replace(path, lines.reject { |line| line.fetch(:type) == "review" })
  end

  def read(path)
    lines = Lyre::State::Lines.read(path).to_a
    [lines, lines.size < File.foreach(path).count]
  end

  def unfinished = File.join(@path, UNFINISHED)

  def paths(*patterns) = Dir.glob(patterns, base: @path).map { |name| File.join(@path, name) }

  def identity(path)
    stat = File.stat(path)
    "#{stat.ino} #{stat.size} #{stat.mtime.to_r}"
  end
end
