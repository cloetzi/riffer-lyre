# frozen_string_literal: true

module Lyre::Schedule::Request
  def self.text(name, prompt, now)
    Lyre::TimeStamp.add(
      "Your scheduled job \"#{name}\" is due. The owner did not write this.\n\n#{prompt}",
      now
    )
  end

  def self.quiet_text(job, now, last_told)
    request = text(job.name, job.prompt, now)
    return request unless last_told

    "#{request}\n\nThis is what the job last told the owner. Don't tell them the same again:\n" \
      "#{Lyre::TimeStamp.add(last_told.text, last_told.at)}"
  end
end
