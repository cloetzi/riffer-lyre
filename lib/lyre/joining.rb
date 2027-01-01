# frozen_string_literal: true

module Lyre::Joining
  STOPPED = "the turn was stopped"

  def self.extension(&)
    Riffer::Rig.extension("joining") do |rig|
      rig.on(:before_request) { |event| yield(event.messages) || [:block, STOPPED] }
    end
  end
end
