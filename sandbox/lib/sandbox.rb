# frozen_string_literal: true

module Sandbox
  LARGEST_FILE = 20 * 1024 * 1024
end

require_relative "sandbox/boxes"
require_relative "sandbox/cut_text"
require_relative "sandbox/evaluator"
require_relative "sandbox/folders"
require_relative "sandbox/server"
require_relative "sandbox/workspaces"
