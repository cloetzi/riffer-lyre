# frozen_string_literal: true

require "test_helper"
require "tmpdir"

describe Lyre::State::Media do
  let(:dir) { Dir.mktmpdir }
  let(:folder) { File.join(dir, "media").tap { |path| Dir.mkdir(path) } }
  let(:media) { Lyre::State::Media.new(folder, Lyre::State::WriteLock.new(dir, patience: 0)) }

  after { FileUtils.remove_entry(dir) }

  def files = Dir.children(folder).sort

  def tidy(*names) = media.tidy { names }

  describe "#keep" do
    it "writes nothing while another command holds the folder" do
      begin
        Lyre::State::WriteLock.new(dir).alone { media.keep("room", "a") }
      rescue Errno::ETIMEDOUT => e
        failure = e.class
      end

      assert_equal([Errno::ETIMEDOUT, []], [failure, files])
    end

    it "writes the bytes as they are into a private file named by their SHA-256, once" do
      names = Array.new(2) { media.keep("room", "\xFF\x00\n".b) }
      path = File.join(folder, names.first)

      assert_equal(
        [[Digest::SHA256.hexdigest("\xFF\x00\n".b)], "\xFF\x00\n".b, 0o600],
        [names.uniq, File.binread(path), File.stat(path).mode & 0o777]
      )
    end
  end

  describe "#hold" do
    it "says that a file is gone" do
      refute(media.hold("room", "gone"))
    end

    it "keeps a file that is there" do
      name = media.keep("room", "a")
      media.release("room")
      held = media.hold("room", name)
      tidy

      assert_equal([true, [name]], [held, files])
    end
  end

  describe "#read" do
    it "gives nothing for a file that is gone" do
      assert_nil(media.read("gone"))
    end

    it "gives the bytes of a file" do
      assert_equal("\xFF\x00\n".b, media.read(media.keep("room", "\xFF\x00\n".b)))
    end
  end

  describe "#tidy" do
    it "asks for no names when there is no file" do
      asked = []
      media.tidy { asked << "asked" }

      assert_empty(asked)
    end

    it "deletes what is neither named nor held by a conversation" do
      named, held, released = %w[a b c].map { |text| media.keep(text, text) }
      %w[a c].each { |conversation| media.release(conversation) }
      tidy(named)

      assert_equal([[named, held].sort, false], [files, files.include?(released)])
    end

    it "deletes a file that a crash left half written" do
      File.write(File.join(folder, "a.new"), "")
      tidy

      assert_empty(files)
    end
  end
end
