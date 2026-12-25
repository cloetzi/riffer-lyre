# frozen_string_literal: true

class AgreeingHost
  attr_reader :questions

  def initialize
    @questions = []
  end

  def capabilities
    Set[:ask, :confirm]
  end

  def ask(question = nil, **)
    @questions << question
    "an answer"
  end

  def confirm(question = nil)
    ask(question)
  end

  def notify(_message = nil, level: :info)
  end

  def progress(_label = nil)
    yield if block_given?
  end
end
