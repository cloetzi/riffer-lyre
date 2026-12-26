# frozen_string_literal: true

module Lyre::ModelFailure
  def self.message(error)
    Lyre::OneLine.of(Riffer::Rig::Runtime::ErrorMessage.of(error))
  end
end
