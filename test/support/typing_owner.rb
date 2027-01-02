# frozen_string_literal: true

class TypingOwner
  ADDRESS = %r{^http\S+?/authorize\?\S+$}

  def initialize(out, answers)
    @out = out
    @answers = answers
  end

  def tty? = false

  def gets
    answer = @answers.shift
    answer.is_a?(Proc) ? answer.call(@out.string[ADDRESS]) : answer
  end
end
