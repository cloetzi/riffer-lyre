# frozen_string_literal: true

module ScriptedProvider
  NAME = :scripted
  ENVIRONMENT = {"SCRIPTED_API_KEY" => "x"}.freeze

  class Factory
    def initialize(&build)
      @build = build
    end

    def new(**) = @build.call
  end

  def self.answer_with(*responses)
    provider = Riffer::Providers::Mock.new(responses:)
    register { provider }
    provider
  end

  def self.follow(*script)
    provider = Riffer::Providers::Mock.new(responses: script.map { |step| step.is_a?(Hash) ? step : {} })
    provider.define_singleton_method(:execute_stream) do |params, events, **kwargs|
      step = script.shift
      step.is_a?(Hash) ? super(params, events, **kwargs) : raise(step)
    end

    register { provider }
    provider
  end

  def self.fail_after(text, error)
    provider = Riffer::Providers::Mock.new
    provider.define_singleton_method(:execute_stream) do |_params, events, **_|
      events << Riffer::StreamEvents::TextDelta.new(text)
      raise error
    end

    register { provider }
    provider
  end

  def self.register(&)
    factory = Factory.new(&)
    Riffer::Providers::Repository.register(NAME) { factory }
  end

  def self.unregister
    Riffer::Providers::Repository.unregister(NAME)
  end
end
