# frozen_string_literal: true

class FakeFiles
  def initialize(contents)
    @contents = contents
  end

  def paths = @contents.keys

  def read(path) = @contents.fetch(path)
end
