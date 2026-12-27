# frozen_string_literal: true

require "psych"

module Learning
  Chat = Data.define(:at, :says)
  Conversation = Data.define(:name, :shows, :answers, :chats, :checks, :read)

  FOLDER = File.join(__dir__, "conversations")

  def self.conversations
    Dir.glob("#{FOLDER}/*.yml").map { |path| conversation(File.basename(path, ".yml"), Psych.load_file(path)) }
  end

  def self.conversation(name, written)
    Conversation.new(
      name:,
      shows: written.fetch("shows"),
      answers: written.fetch("answers", {}),
      chats: written.fetch("chats").map { |chat| Chat.new(at: chat.fetch("at"), says: chat.fetch("says")) },
      checks: written.fetch("checks"),
      read: written.fetch("read", [])
    )
  end
end
