# frozen_string_literal: true

module Lyre::Schedule::Request
  def self.text(job, now)
    Lyre::TimeStamp.add(
      "Your scheduled job \"#{job.name}\" is due. The owner did not write this.\n\n#{job.prompt}",
      now
    )
  end

  def self.quiet_text(job, now, last_told)
    return text(job, now) unless last_told

    "#{text(job, now)}\n\nThis is what the job last told the owner. Don't tell them the same again:\n" \
      "#{Lyre::TimeStamp.add(last_told.text, last_told.at)}"
  end
end
