# frozen_string_literal: true

require "digest"

class Lyre::State::Media
  def initialize(dir, writes)
    @dir = dir
    @writes = writes
    @mutex = Mutex.new
    # @type var held: Hash[String, Array[String]]
    held = {}
    @held = held
  end

  def keep(conversation, bytes)
    name = Digest::SHA256.hexdigest(bytes)
    @mutex.synchronize do
      path = File.join(@dir, name)
      @writes.share { Lyre::State::Folder.replace_file(path, bytes) } unless File.exist?(path)
      add(conversation, name)
    end

    name
  end

  def hold(conversation, name)
    @mutex.synchronize do
      found = File.exist?(File.join(@dir, name))
      add(conversation, name) if found
      found
    end
  end

  def read(name)
    File.binread(File.join(@dir, name))
  rescue Errno::ENOENT
    nil
  end

  def release(conversation) = @mutex.synchronize { @held.delete(conversation) }

  def tidy
    @mutex.synchronize do
      saved = Dir.children(@dir)
      next if saved.empty?

      unused = saved - yield - @held.values.flatten
      @writes.share { unused.each { |name| File.delete(File.join(@dir, name)) } }
    end
  end

  private

  def add(conversation, name)
    @held[conversation] = [*@held[conversation], name]
  end
end
