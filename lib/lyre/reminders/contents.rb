# frozen_string_literal: true

module Lyre::Reminders::Contents
  extend self

  CHECK_IN = <<~TEXT
    Earlier the owner said: "%s"
    Check in with them about it, unless a later message above, or what you remember, already says how it turned out or that it is off. Answer with exactly one of these:
    - NOTHING, if it is already known
    - one short question to the owner, in their language, if it is not known yet
  TEXT
    .strip
  SILENT = "If there is nothing to tell the owner, answer only NOTHING."

  def text(reminder) = reminder.about ? nil : reminder.text

  def prompt(reminder)
    about = reminder.about
    about ? format(CHECK_IN, about) : reminder.prompt
  end

  def repeated_prompt(reminder)
    prompt = prompt(reminder)
    reminder.prompt ? "#{prompt}\n\n#{SILENT}" : prompt
  end
end
