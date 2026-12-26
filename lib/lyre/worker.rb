# frozen_string_literal: true

module Lyre::Worker
  def self.start(failed:)
    Thread.new do
      yield
    rescue Exception => e
      failed.call(e.class.to_s)
    end
  end
end
