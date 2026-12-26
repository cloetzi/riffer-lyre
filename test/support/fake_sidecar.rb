# frozen_string_literal: true

class FakeSidecar
  attr_reader :written

  def initialize(*events)
    @written = Queue.new
    @events = Queue.new
    events.each { |event| report(event) }
  end

  def report(event) = @events << event

  def write(command)
    @written << command
    @on_write&.call(command)
  end

  def on_write(&block)
    @on_write = block
    self
  end

  def each_event
    while (event = @events.pop)
      yield(event)
    end
  end

  def finish = @events.close

  def close
    @closed = true
    finish
  end

  def closed? = !!@closed
end
