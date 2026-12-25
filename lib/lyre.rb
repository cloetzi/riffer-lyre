# frozen_string_literal: true

require "mcp"
require "riffer/rig"
require "securerandom"
require "timeout"
require "zeitwerk"

loader = Zeitwerk::Loader.for_gem
loader.inflector.inflect("version" => "VERSION")
loader.setup

module Lyre
end
