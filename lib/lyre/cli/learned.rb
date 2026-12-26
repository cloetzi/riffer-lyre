# frozen_string_literal: true

module Lyre::CLI::Learned
  extend self

  NOTHING = "Lyre has learned nothing yet."
  NOT_A_REMINDER = "(Lyre does not understand this one and leaves it alone.)"
  CLOCK = -> { Time.now }

  def list(state_dir, out:, err:, clock: CLOCK)
    with_beside(state_dir, err) do |beside|
      learned = beside.learned(clock:)
      profile_skills = beside.profile_skills
      entries = learned.files.to_h { |file| [file, learned.entries(file)] }.reject { |_file, texts| texts.empty? }
      made = made_by(learned.changes)
      lines = entries.flat_map { |file, texts|
        [
          titled(file, profile_skills),
          *texts.flat_map { |text| described(readable(file, text, clock.call), made.fetch([file, text])) },
          ""
        ]
      }
      out.puts(lines.empty? ? NOTHING : lines[...-1])
      0
    end
  end

  def log(state_dir, out:, err:, clock: CLOCK)
    with_learned(state_dir, err, clock) do |learned|
      lines = learned.changes.reverse.flat_map { |change|
        [
          heading(change),
          *change.edits.flat_map { |edit|
            shown(edit)
          }
        ]
      }
      out.puts(lines.empty? ? NOTHING : lines)
      0
    end
  end

  def undo(state_dir, id, out:, err:, clock: CLOCK)
    with_learned(state_dir, err, clock) do |learned|
      result = learned.undo(id, source: Lyre::State::Learned::OWNER)
      case result
      when Lyre::State::Learned::Refused
        err.puts("nothing was undone: #{result.reason}")
        1
      else
        out.puts("Change #{id} is undone, as change #{result.id}. Each conversation notices with its next episode.")
        0
      end
    end
  end

  private

  def with_learned(state_dir, err, clock)
    with_beside(state_dir, err) { |beside| yield(beside.learned(clock:)) }
  end

  def with_beside(state_dir, err, &)
    Lyre::State.open_beside(state_dir, profile: nil, &)
  rescue Lyre::Invalid => e
    err.puts(e.problems)
    1
  rescue SystemCallError => e
    err.puts("what Lyre learned cannot be read or changed: #{e.message}")
    1
  end

  def made_by(changes)
    changes.flat_map { |change| change.edits.map { |edit| [[edit.file, edit.after], change] } }.to_h
  end

  def titled(file, profile_skills)
    return "#{file} (offered, waits for your \"yes\")" if file.match?(Lyre::State::Learned::OFFER_FILE)
    return file unless profile_skills.include?(file[Lyre::State::Learned::SKILL_FILE, 1])

    "#{file} (not used, because the profile has a skill with this name)"
  end

  def described(text, change)
    [marked("- ", text), "  (#{time(change)}, change #{change.id})"]
  end

  def readable(file, text, now)
    return text unless file == Lyre::Reminders::FILE

    reminder = Lyre::Reminders::Format.load(text)
    reminder ? Lyre::Reminders::Words.line(reminder, now) : "#{text}\n#{NOT_A_REMINDER}"
  end

  def heading(change)
    undoes = change.undoes
    "#{change.id}  #{time(change)}  #{change.source}#{", takes back change #{undoes}" if undoes}"
  end

  def shown(edit)
    before = edit.before
    after = edit.after
    ["  #{edit.file}", (marked("  - ", before) if before), (marked("  + ", after) if after)].compact
  end

  def marked(mark, text) = "#{mark}#{Lyre::Printable.of(text).gsub("\n", "\n#{" " * mark.length}")}"

  def time(change) = Time.new(change.at).getlocal.strftime("%F %R")
end
