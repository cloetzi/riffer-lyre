# frozen_string_literal: true

module Lyre::ModelFailure
  def self.message(error)
    Lyre::OneLine.of(with_address(error))
  end

  def self.with_address(error)
    return "#{error.message} url=#{error.url}" if error.is_a?(OpenAI::Errors::APIConnectionError)

    Riffer::Rig::Runtime::ErrorMessage.of(error)
  end

  private_class_method :with_address
end
