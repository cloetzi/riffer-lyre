# frozen_string_literal: true

require "date"

class Learning::Clock
  def initialize = set(Time.now)

  def set(time)
    @time = time
    @set_at = seconds
  end

  def call = @time + (seconds - @set_at)

  def seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC)

  def rule_dates
    clock = self
    Date.define_singleton_method(:today) { clock.call.to_date }
  end
end
