# frozen_string_literal: true

require "digest"

class Lyre::Reminders
  FILE = Lyre::State::Learned::JOBS
  MOST = 50
  ID_LENGTH = 6

  def initialize(learned)
    @learned = learned
  end

  def all
    @learned
      .entries(FILE)
      .filter_map { |entry|
        reminder = Format.load(entry)
        Saved.new(id: Digest::SHA256.hexdigest(entry)[0, ID_LENGTH].to_s, entry:, reminder:) if reminder
      }
      .first(MOST)
  end

  def full? = all.size >= MOST

  def add(reminder, episode:, source: "model") = change(nil, Format.dump(reminder), source:, episode:)

  def replace(saved, reminder, episode:) = change(saved.entry, Format.dump(reminder), source: "model", episode:)

  def remove(saved, source:, episode: nil) = change(saved.entry, nil, source:, episode:)

  private

  def change(before, after, source:, episode:)
    edit = Lyre::State::Learned::Edit.new(file: FILE, before:, after:)
    @learned.change([edit], source:, episode:, max_chars: nil)
  end
end
