# frozen_string_literal: true

require_relative "lib/sandbox"

Sandbox::Boxes.new(IO.for_fd(3, "r"), IO.for_fd(4, "w")).serve
