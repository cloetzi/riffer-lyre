# frozen_string_literal: true

require "date"
require "mcp"
require "riffer/rig"
require "securerandom"
require "timeout"
require "zeitwerk"

# riffer reads SKILL.md in the locale's encoding, so a non-ASCII skill raises under
# LC_ALL=C: https://github.com/cloetzi/riffer-lyre/issues/36
Encoding.default_external = Encoding::UTF_8

autoload(:OpenAI, "openai")

loader = Zeitwerk::Loader.for_gem
loader.inflector.inflect("cli" => "CLI", "version" => "VERSION")
loader.setup

module Lyre
end
