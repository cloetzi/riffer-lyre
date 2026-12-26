# frozen_string_literal: true

class Lyre::State::Beside
  def initialize(path, writes)
    @path = path
    @writes = writes
    freeze
  end

  def hold_writes = @writes.alone { yield(@path) }

  def learned(clock:) = Lyre::State::Learned.new(File.join(@path, "learned"), @writes, clock:)
end
