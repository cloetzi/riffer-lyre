# frozen_string_literal: true

class Lyre::Extensions::Loaded
  # @dynamic contents
  attr_reader :contents

  def initialize(contents, &build)
    @contents = contents
    @build = build
    freeze
  end

  def build(offer) = @build.call(offer)
end
