# frozen_string_literal: true

require "support/session_header"

module SavedEpisode
  def self.start(sessions, id: "a", conversation: "room", at: Time.utc(2026, 1, 2))
    recorded_at = Lyre::State::Transcript.timestamp(at)
    episode = Lyre::State::Episode.new(id:, conversation:, previous: nil, fingerprint: "one", recorded_at:)
    message = Riffer::Rig::Stores::MessageEntry.new(message: {role: "user", content: "Hello"}, recorded_at:)
    sessions.start(id, [SessionHeader.build(id:), episode, message])
  end

  def self.closings(sessions, id: "a") = sessions.read(id).grep(Lyre::State::Closing).map(&:reason)

  def self.start_in(state_dir)
    Lyre::State::Folder.create(state_dir)
    folder = Lyre::State::Folder.create(File.join(state_dir, "runtime/sessions"))
    Lyre::State::Sessions.new(folder, Lyre::State::WriteLock.new(state_dir)).tap { |sessions| start(sessions) }
  end

  def self.wait_until_closed(sessions)
    deadline = Time.now + 10
    sleep(0.01) until closings(sessions).any? || Time.now > deadline
  end
end
