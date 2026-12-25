# frozen_string_literal: true

require "zeitwerk"

loader = Zeitwerk::Loader.for_gem
loader.inflector.inflect("version" => "VERSION")
loader.setup

module Lyre
end
