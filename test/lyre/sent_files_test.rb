# frozen_string_literal: true

require "test_helper"
require "support/attachments"
require "support/conversation_folder"
require "support/owner_prompt"
require "support/scripted_provider"

describe Lyre::SentFiles do
  let(:folder) { ConversationFolder.new }
  let(:episodes) { folder.kept_conversations.episodes("room") }
  let(:files) { Lyre::SentFiles.new(episodes, folder.media) }

  before { ScriptedProvider.answer_with }

  after do
    ScriptedProvider.unregister
    folder.remove
  end

  def start
    runtime = Riffer::Rig::Runtime.new("scripted/model", cwd: "/profile")
    episodes.start(runtime, episodes.carried)
  end

  def save(*attachments)
    episodes.save(Riffer::Messages::User.new("Look"), OwnerPrompt.build("Look", attachments:))
  end

  def keep(bytes) = folder.media.keep("room", bytes)

  describe "#name" do
    it "gives the second of two files with one name a number, and the same file its name again" do
      names = %w[one two one three].map { |sha256| files.name("a.csv", sha256) }

      assert_equal(%w[a.csv a-2.csv a.csv a-3.csv], names)
    end

    it "knows the names of the open episode, also of a file that was deleted" do
      start
      save(Attachments.file("a.csv", sha256: "one"), Attachments.file("a-2.csv"))

      assert_equal(%w[a.csv a-3.csv], %w[one two].map { |sha256| files.name("a.csv", sha256) })
    end
  end

  describe "#paths" do
    it "has the files of the open episode that were kept, with their places" do
      before = files.paths
      start
      save(Attachments.photo(sha256: "photo"), Attachments.file("a.csv", sha256: "one"), Attachments.file("b.csv"))

      assert_equal([[], ["received/a.csv"]], [before, files.paths])
    end
  end

  describe "#read" do
    it "gives the bytes of a file that is still there" do
      start
      save(Attachments.file("a.csv", sha256: keep("one")), Attachments.file("b.csv", sha256: "gone"))

      assert_equal(["one", nil], files.paths.map { |path| files.read(path) })
    end
  end
end
