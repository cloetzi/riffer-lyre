# frozen_string_literal: true

class Lyre::State::Beside
  def initialize(path, writes)
    @path = path
    @writes = writes
    freeze
  end

  def hold_writes = @writes.alone { yield(@path) }

  def profile_skills
    path = Lyre::State.profile_skills_path(@path)
    File.exist?(path) ? Lyre::State::Lines.read(path).flat_map { |line| line.fetch(:names) }.to_a : []
  end

  def sign_ins = Lyre::State.sign_ins(@path, @writes)

  def learned(clock:) = Lyre::State::Learned.new(File.join(@path, "learned"), @writes, clock:)
end
