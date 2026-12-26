# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"

describe Lyre::State::WriteLock do
  let(:dir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(dir) }

  def lock(patience: 30) = Lyre::State::WriteLock.new(dir, patience:)

  def beside_process(mode)
    held, holding = IO.pipe
    release, releasing = IO.pipe
    child_lock = lock
    process = fork do
      releasing.close
      child_lock.public_send(mode) do
        holding.puts("held")
        release.read
      end

      exit!(0)
    end

    holding.close
    held.gets
    yield(process, releasing)
  ensure
    releasing.close
    Process.wait(process)
  end

  it "fails a write that waited too long for a process that holds the folder" do
    beside_process(:alone) do
      assert_raises_with_message(
        Errno::ETIMEDOUT,
        "#{Errno::ETIMEDOUT.new.message} - another command holds #{dir}/write-lock"
      ) { lock(patience: 0).share { :written } }
    end
  end

  it "fails to hold the folder while a write of another process takes too long" do
    beside_process(:share) do
      assert_raises(Errno::ETIMEDOUT) { lock(patience: 0).alone { :held } }
    end
  end

  it "goes on with a waiting write once the folder is free" do
    beside_process(:alone) do |_process, releasing|
      write = Thread.new { lock.share { :written } }
      waited = write.join(0.05).nil?
      releasing.close

      assert_equal([true, :written], [waited, write.value])
    end
  end

  it "lets writes of two processes happen at once" do
    beside_process(:share) { assert_equal(:written, lock(patience: 0).share { :written }) }
  end

  it "is free after the process that held it was killed" do
    beside_process(:alone) do |process, _releasing|
      Process.kill("KILL", process)

      assert_equal(:written, lock.share { :written })
    end
  end

  it "is free after its block raised" do
    begin
      lock.alone { raise IOError, "gone" }
    rescue IOError
      nil
    end

    assert_equal(:written, lock(patience: 0).share { :written })
  end
end
