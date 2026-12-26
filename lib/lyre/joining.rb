# frozen_string_literal: true

module Lyre::Joining
  def self.extension(&)
    Riffer::Rig.extension("joining") do |rig|
      rig.on(:before_request) { |event| yield(event.messages) }
    end
  end
end
