# frozen_string_literal: true

class Lyre::Invalid < StandardError
  # @dynamic problems
  attr_reader :problems

  def initialize(problems)
    super(problems.join("\n"))
    @problems = problems
  end
end
