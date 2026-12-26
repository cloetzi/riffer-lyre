# frozen_string_literal: true

class Lyre::State::WriteLock
  FILE = "write-lock"
  PATIENCE = 5
  PAUSE = 0.01

  def initialize(dir, patience: PATIENCE)
    @path = File.join(dir, FILE)
    @patience = patience
    freeze
  end

  def share(&) = hold(File::LOCK_SH, &)

  def alone(&) = hold(File::LOCK_EX, &)

  private

  def hold(mode)
    File.open(@path, File::RDWR | File::CREAT, Lyre::State::Folder::PRIVATE_FILE) do |file|
      wait_for(file, mode)
      yield
    end
  end

  def wait_for(file, mode)
    give_up_at = now + @patience
    until file.flock(mode | File::LOCK_NB)
      raise Errno::ETIMEDOUT, "another command holds #{@path}" if now >= give_up_at

      sleep(PAUSE)
    end
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
