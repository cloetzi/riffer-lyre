# frozen_string_literal: true

class Lyre::Photos::Budget
  def initialize(bytes)
    @left = bytes
  end

  def spent? = @left.zero?

  def take?(bytes)
    fits = bytes <= @left
    @left = fits ? @left - bytes : 0
    fits
  end
end
